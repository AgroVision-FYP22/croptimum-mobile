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


def read_list(path: Path) -> list[str]:
    """Read a file list: one relative path per line, `#` lines ignored."""
    lines = path.read_text(encoding="utf-8").splitlines()
    return [line for line in lines if line and not line.startswith("#")]


def label_of(relative_path: str) -> str:
    """The class folder name of a `<label>/<file>` path."""
    return relative_path.split("/", 1)[0]
