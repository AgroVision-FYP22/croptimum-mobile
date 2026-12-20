"""Helpers shared by the conversion scripts. No TensorFlow import, so tests stay fast."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path

import numpy as np
import yaml
from PIL import Image, ImageOps

INPUT_SIZE = 224
RESAMPLE = {
    "bilinear": Image.Resampling.BILINEAR,
    "bicubic": Image.Resampling.BICUBIC,
}
RESIZE_METHOD = "bilinear"
IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png"}
# Rebuilt against published model, on real images.
COMPARISON_IMAGES = 20
PROBABILITY_FLOOR = 1e-7  # smaller probabilities are float32 noise
LOG_PROBABILITY_TOLERANCE = 1e-3


def sha256_file(path: Path) -> str:
    """Hex SHA-256 of a file."""
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def canonical_json(value: object) -> str:
    """Sorted keys, no whitespace, UTF-8 text, no NaN or Infinity."""
    return json.dumps(
        value,
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=False,
        allow_nan=False,
    )


def preprocessing_hash(input_spec: dict) -> str:
    """SHA-256 of the canonical JSON of the manifest's `input` object."""
    return hashlib.sha256(canonical_json(input_spec).encode("utf-8")).hexdigest()


def sha256_text(path: Path) -> str:
    """SHA-256 of a text file with LF line endings, whatever the checkout used."""
    return hashlib.sha256(path.read_bytes().replace(b"\r\n", b"\n")).hexdigest()


def check_ontology(path: Path, recorded: dict) -> None:
    """The ontology must be the recorded file."""
    actual = sha256_text(path)
    if actual != recorded["sha256"]:
        raise ValueError(f"ontology SHA-256 is {actual}, not the recorded one")


def load_visual_crops(ontology_path: Path) -> dict[str, str]:
    """Map each visual-class `pv_label` in the disease ontology to its crop."""
    with open(ontology_path, encoding="utf-8") as handle:
        records = yaml.safe_load(handle)
    crops: dict[str, str] = {}
    for record in records:
        if not record.get("has_visual_class"):
            continue
        label = record["pv_label"]
        if label in crops:
            raise ValueError(f"duplicate pv_label in ontology: {label}")
        crops[label] = record["crop"]
    if not crops:
        raise ValueError("ontology has no visual classes")
    return crops


def map_labels(model_labels: list[str], pv_labels: list[str]) -> dict[str, str]:
    """Map model labels to ontology `pv_label`s, ignoring letter case only.

    Every `pv_label` must match exactly one model label. Extra model labels are
    left unmapped.
    """
    by_folded: dict[str, list[str]] = {}
    for label in model_labels:
        by_folded.setdefault(label.casefold(), []).append(label)

    mapping: dict[str, str] = {}
    missing: list[str] = []
    for pv_label in pv_labels:
        matches = by_folded.get(pv_label.casefold(), [])
        if len(matches) > 1:
            raise ValueError(f"ambiguous model labels for {pv_label}: {matches}")
        if not matches:
            missing.append(pv_label)
            continue
        mapping[matches[0]] = pv_label
    if missing:
        raise ValueError(f"model does not cover: {sorted(missing)}")
    return mapping


def load_image(path: Path, resize: str = RESIZE_METHOD) -> np.ndarray:
    """Decode, apply EXIF orientation and resize to a 1x224x224x3 array, 0..255.

    The whole image is squashed to the square (no crop). Pillow's resampling is
    antialiased when shrinking.
    """
    with Image.open(path) as image:
        rgb = ImageOps.exif_transpose(image).convert("RGB")
        resized = rgb.resize((INPUT_SIZE, INPUT_SIZE), RESAMPLE[resize])
    return np.asarray(resized, dtype=np.float32)[np.newaxis, ...]


def quantise(values: np.ndarray, scale: float, zero_point: int) -> np.ndarray:
    """Real values to int8."""
    if scale <= 0:
        raise ValueError("scale must be positive")
    quantised = np.round(values / scale) + zero_point
    return np.clip(quantised, -128, 127).astype(np.int8)


def dequantise(values: np.ndarray, scale: float, zero_point: int) -> np.ndarray:
    """Int8 values back to real values."""
    return (values.astype(np.float32) - zero_point) * scale


def masked_probabilities(logits: np.ndarray, indices: list[int]) -> np.ndarray:
    """Softmax over only the logits at `indices`, in the order given.

    Equal to a full softmax followed by masking and renormalising.
    """
    if not indices:
        raise ValueError("no indices to score")
    selected = np.asarray(logits, dtype=np.float64)[indices]
    exponent = np.exp(selected - selected.max())
    return exponent / exponent.sum()


def comparison_paths(holdout: list[str]) -> list[str]:
    """Evenly spaced holdout images for the rebuilt-model comparison."""
    step = len(holdout) // COMPARISON_IMAGES
    if step < 1:
        raise ValueError(f"holdout has fewer than {COMPARISON_IMAGES} images")
    return holdout[::step][:COMPARISON_IMAGES]


def compare_predictions(expected: np.ndarray, actual: np.ndarray) -> dict:
    """Top-1 matches and the largest log-probability difference, per batch."""

    def log(probabilities: np.ndarray) -> np.ndarray:
        values = np.asarray(probabilities, dtype=np.float64)
        return np.log(np.maximum(values, PROBABILITY_FLOOR))

    if expected.shape != actual.shape:
        raise ValueError(f"shapes differ: {expected.shape} and {actual.shape}")
    return {
        "images": len(expected),
        "sameTop1": int(np.sum(expected.argmax(axis=1) == actual.argmax(axis=1))),
        "maxLogDifference": float(np.max(np.abs(log(expected) - log(actual)))),
    }


def tensor_quantisation(interpreter) -> dict[str, dict]:
    """Shape, type, scale and zero point of a LiteRT model's input and output."""
    result = {}
    for name, details in (
        ("input", interpreter.get_input_details()),
        ("output", interpreter.get_output_details()),
    ):
        if len(details) != 1:
            raise ValueError(f"expected one {name} tensor, got {len(details)}")
        scale, zero_point = details[0]["quantization"]
        result[name] = {
            "shape": [int(size) for size in details[0]["shape"]],
            "dtype": np.dtype(details[0]["dtype"]).name,
            "scale": float(scale),
            "zeroPoint": int(zero_point),
        }
    return result


def check_manifest(
    manifest: dict, artifacts_dir: Path, catalogue: dict, tensors: dict
) -> None:
    """The manifest must match the files, the int8 tensors and labels.json."""
    for entry in manifest["files"]:
        path = artifacts_dir / entry["file"]
        if path.stat().st_size != entry["bytes"]:
            raise ValueError(f"{entry['file']}: size differs from the manifest")
        if sha256_file(path) != entry["sha256"]:
            raise ValueError(f"{entry['file']}: SHA-256 differs from the manifest")
    if preprocessing_hash(manifest["input"]) != manifest["preprocessingHash"]:
        raise ValueError("preprocessingHash differs from the input object")
    if manifest["labels"] != catalogue["labels"]:
        raise ValueError("manifest labels differ from labels.json")
    if manifest["labelMapSource"] != catalogue["labelMapSource"]:
        raise ValueError("manifest labelMapSource differs from labels.json")

    spec = manifest["input"]
    shapes = {
        "input": [1, spec["height"], spec["width"], spec["channels"]],
        "output": [1, len(manifest["labels"])],
    }
    for side in ("input", "output"):
        if tensors[side]["shape"] != shapes[side]:
            raise ValueError(f"int8 {side} shape is {tensors[side]['shape']}")
        for key in ("dtype", "scale", "zeroPoint"):
            if manifest[side][key] != tensors[side][key]:
                raise ValueError(f"{side} {key} differs from the int8 model")


def read_list(path: Path) -> list[str]:
    """Read a file list: one relative path per line, `#` lines ignored."""
    lines = path.read_text(encoding="utf-8").splitlines()
    return [line for line in lines if line and not line.startswith("#")]


def label_of(relative_path: str) -> str:
    """The class folder name of a `<label>/<file>` path."""
    return relative_path.split("/", 1)[0]
