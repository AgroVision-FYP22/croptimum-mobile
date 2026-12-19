"""Write what the Python preprocessing gives, for the Dart tests to match.

The reference is `load_image` and `quantise` from `ml/disease_classifier`, the
functions the int8 model was converted and verified with.

Run with that folder's environment, from this package:

    python -B tool/make_parity_fixtures.py

writes the committed synthetic fixtures. With `--dataset-root`,
`--artifacts-dir` and `--out-dir` it instead writes references for real images
to a folder outside git, for the `model` tests.
"""

from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import sys
from pathlib import Path

PACKAGE = Path(__file__).resolve().parents[1]
CLASSIFIER = PACKAGE.parents[1] / "ml" / "disease_classifier"
sys.path.insert(0, str(CLASSIFIER))

import numpy as np
from common import load_image, quantise, read_list
from PIL import Image

SEED = 20261214


def input_spec() -> dict:
    manifest = json.loads((CLASSIFIER / "manifest.json").read_text(encoding="utf-8"))
    return manifest["input"]


def tensor_of(path: Path) -> bytes:
    """The int8 input tensor Python builds from an image file."""
    spec = input_spec()
    return quantise(load_image(path), spec["scale"], spec["zeroPoint"]).tobytes()


def write_gzip(path: Path, content: bytes) -> None:
    path.write_bytes(gzip.compress(content, mtime=0))


def pattern(width: int, height: int, grain: float = 0.0) -> np.ndarray:
    """Soft blobs, hard edges and gradients; not a photo of anything."""
    y, x = np.mgrid[0:height, 0:width].astype(np.float64)
    u, v = x / width, y / height
    red = 90 + 120 * u + 30 * np.sin(17 * v)
    green = 60 + 150 * np.exp(-((u - 0.45) ** 2 + (v - 0.55) ** 2) * 9)
    blue = np.where((np.floor(u * 9) + np.floor(v * 7)) % 2 == 0, 60.0, 170.0)
    image = np.stack([red, green, blue], axis=-1)
    if grain:
        noise = np.random.default_rng(SEED).normal(0, grain, (height, width))
        image += noise[..., None]
    return np.clip(image, 0, 255).astype(np.uint8)


def rotated(orientation: int) -> bytes:
    exif = Image.Exif()
    exif[0x0112] = orientation
    return exif.tobytes()


def synthetic(out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)

    def rgb(width: int, height: int, grain: float = 0.0) -> Image.Image:
        return Image.fromarray(pattern(width, height, grain))

    # An alpha channel that hides nothing: under transparent pixels the phone's
    # codec and Pillow differ.
    opaque = rgb(200, 150).convert("RGBA")

    # Name, image, how to save it, and the allowed mean difference in levels
    # (None: the tensor must be identical).
    cases = [
        ("down.png", rgb(320, 240), {}, None),
        ("up.png", rgb(96, 80), {}, None),
        ("same_size.png", rgb(224, 224, 6), {}, None),
        ("mixed.png", rgb(151, 300), {}, None),
        ("bound.png", rgb(1024, 97), {}, None),
        ("grey.png", rgb(150, 131).convert("L"), {}, None),
        ("opaque_alpha.png", opaque, {}, None),
        ("portrait.jpg", rgb(300, 900, 5), {"quality": 90}, None),
        ("photo.jpg", rgb(640, 480, 5), {"quality": 90}, None),
        ("rotated.jpg", rgb(640, 400, 5), {"quality": 90, "exif": rotated(6)}, None),
        ("mirrored.jpg", rgb(301, 257), {"quality": 95, "exif": rotated(5)}, None),
        ("lossless.webp", rgb(300, 260), {"lossless": True}, None),
        ("lossy.webp", rgb(480, 360, 4), {"quality": 85}, None),
        ("large.jpg", rgb(1600, 1200, 4), {"quality": 80}, 2.0),
        (
            "large_rotated.jpg",
            rgb(1500, 1100),
            {"quality": 85, "exif": rotated(6)},
            2.0,
        ),
        ("large.png", rgb(1600, 1200), {}, 2.0),
        ("large.webp", rgb(2048, 1536, 4), {"quality": 80}, 2.0),
    ]
    listed = []
    for name, image, options, tolerance in cases:
        path = out_dir / name
        image.save(path, **options)
        tensor = tensor_of(path)
        case = {"file": name, "sha256": hashlib.sha256(tensor).hexdigest()}
        if tolerance is not None:
            write_gzip(out_dir / f"{name}.tensor.gz", tensor)
            case["tolerance"] = tolerance
        listed.append(case)
    text = json.dumps(listed, indent=2) + "\n"
    (out_dir / "cases.json").write_text(text, encoding="utf-8", newline="\n")


def real(out_dir: Path, dataset_root: Path, artifacts_dir: Path) -> None:
    from ai_edge_litert.interpreter import Interpreter

    spec = input_spec()
    interpreter = Interpreter(model_path=str(artifacts_dir / "disease_int8.tflite"))
    interpreter.allocate_tensors()
    input_index = interpreter.get_input_details()[0]["index"]
    output_index = interpreter.get_output_details()[0]["index"]

    def logits(path: Path) -> list[int]:
        tensor = quantise(load_image(path), spec["scale"], spec["zeroPoint"])
        interpreter.set_tensor(input_index, tensor)
        interpreter.invoke()
        return [int(value) for value in interpreter.get_tensor(output_index)[0]]

    out_dir.mkdir(parents=True, exist_ok=True)
    lists = CLASSIFIER / "file_lists"

    check = read_list(lists / "preprocess_check.txt")
    result: dict = {"check": [], "large": [], "holdout": []}
    for relative in check:
        path = dataset_root / relative
        result["check"].append(
            {
                "path": relative,
                "sha256": hashlib.sha256(tensor_of(path)).hexdigest(),
                "logits": logits(path),
            }
        )

    # Dataset leaves enlarged to phone-photo sizes, with sensor-like grain.
    rng = np.random.default_rng(SEED)
    sizes = [(1600, 1200), (2048, 1536), (4000, 3000), (5000, 3750)]
    for index, relative in enumerate(check):
        size = sizes[index % len(sizes)]
        with Image.open(dataset_root / relative) as source:
            large = source.convert("RGB").resize(size, Image.Resampling.BICUBIC)
        noise = rng.normal(0, 4, (size[1], size[0]))[..., None]
        array = np.clip(np.asarray(large, np.float64) + noise, 0, 255)
        name = f"large{index:02d}.jpg"
        path = out_dir / name
        Image.fromarray(array.astype(np.uint8)).save(path, quality=85)
        write_gzip(out_dir / f"{name}.tensor.gz", tensor_of(path))
        result["large"].append({"file": name, "logits": logits(path)})

    for relative in read_list(lists / "holdout.txt"):
        entry = {"path": relative, "logits": logits(dataset_root / relative)}
        result["holdout"].append(entry)

    (out_dir / "real.json").write_text(json.dumps(result), encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dataset-root", type=Path)
    parser.add_argument("--artifacts-dir", type=Path)
    parser.add_argument("--out-dir", type=Path)
    args = parser.parse_args()
    given = [args.dataset_root, args.artifacts_dir, args.out_dir]
    if not any(given):
        synthetic(PACKAGE / "test" / "fixtures" / "parity")
    elif all(given):
        real(args.out_dir, args.dataset_root, args.artifacts_dir)
    else:
        parser.error("give --dataset-root, --artifacts-dir and --out-dir together")


if __name__ == "__main__":
    main()
