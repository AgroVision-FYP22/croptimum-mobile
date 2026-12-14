"""Check the converted models against the original and write the report.

Exits non-zero if the manifest doesn't match the files, the original model
misclassifies a preprocessing check image, or an agreement threshold is missed.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np
from ai_edge_litert.interpreter import Interpreter

from common import (
    RESIZE_METHOD,
    dequantise,
    label_of,
    load_image,
    load_visual_crops,
    masked_probabilities,
    preprocessing_hash,
    quantise,
    read_list,
    sha256_file,
)
from convert import HERE, inference_models, load_source_model

FLOAT_THRESHOLD = 0.995  # original vs float32 top-1 agreement
INT8_THRESHOLD = 0.98  # float32 vs int8 top-1 agreement
CROPS = ("tomato", "potato", "capsicum")


class LiteRtModel:
    """Run one `.tflite` file on a raw 0..255 image and return real logits."""

    def __init__(self, path: Path):
        self._interpreter = Interpreter(model_path=str(path))
        self._interpreter.allocate_tensors()
        self._input = self._interpreter.get_input_details()[0]
        self._output = self._interpreter.get_output_details()[0]

    def __call__(self, image: np.ndarray) -> np.ndarray:
        if self._input["dtype"] == np.int8:
            image = quantise(image, *self._input["quantization"])
        self._interpreter.set_tensor(self._input["index"], image)
        self._interpreter.invoke()
        output = self._interpreter.get_tensor(self._output["index"])[0]
        if self._output["dtype"] == np.int8:
            return dequantise(output, *self._output["quantization"])
        return output.copy()


def check_manifest(manifest: dict, artifacts_dir: Path) -> None:
    """Sizes, hashes and the preprocessing hash must match what is on disk."""
    for entry in manifest["files"]:
        path = artifacts_dir / entry["file"]
        if path.stat().st_size != entry["bytes"]:
            raise ValueError(f"{entry['file']}: size differs from the manifest")
        if sha256_file(path) != entry["sha256"]:
            raise ValueError(f"{entry['file']}: SHA-256 differs from the manifest")
    if preprocessing_hash(manifest["input"]) != manifest["preprocessingHash"]:
        raise ValueError("preprocessingHash differs from the input object")


def evaluate_preprocessing(model, paths, root, manifest) -> dict[str, dict]:
    """Original-model top-1 against folder labels, per resize method."""
    labels = manifest["labels"]
    mapping = manifest["labelToVisualLabel"]
    results = {}
    for resize in ("bilinear", "bicubic"):
        wrong = []
        for relative in paths:
            scores = model.predict(load_image(root / relative, resize), verbose=0)[0]
            predicted = labels[int(np.argmax(scores))]
            if mapping.get(predicted) != label_of(relative):
                wrong.append(f"{label_of(relative)} -> {predicted}")
        results[resize] = {"correct": len(paths) - len(wrong), "wrong": wrong}
    return results


def agreement(first: np.ndarray, second: np.ndarray) -> float:
    """Share of rows with the same top-1 class."""
    return float(np.mean(first.argmax(axis=1) == second.argmax(axis=1)))


def crop_indices(manifest: dict, crops: dict[str, str]) -> dict[str, list[int]]:
    """Output indices that belong to each crop."""
    mapping = manifest["labelToVisualLabel"]
    indices: dict[str, list[int]] = {crop: [] for crop in CROPS}
    for index, label in enumerate(manifest["labels"]):
        if label in mapping:
            indices[crops[mapping[label]]].append(index)
    return indices


def masked_predictions(logits, paths, manifest, crops) -> list[str]:
    """Top-1 visual label per image when only its own crop is scored."""
    indices = crop_indices(manifest, crops)
    predictions = []
    for row, relative in zip(logits, paths, strict=True):
        candidates = indices[crops[label_of(relative)]]
        best = candidates[int(np.argmax(masked_probabilities(row, candidates)))]
        predictions.append(manifest["labelToVisualLabel"][manifest["labels"][best]])
    return predictions


def accuracy(predictions: list[str], paths: list[str], keep) -> float:
    """Share of correct predictions among the images `keep` selects."""
    hits = [
        predicted == label_of(path)
        for predicted, path in zip(predictions, paths, strict=True)
        if keep(label_of(path))
    ]
    return sum(hits) / len(hits)


def percent(value: float) -> str:
    return f"{100 * value:.2f}%"


def table(header: list[str], rows: list[list[str]]) -> list[str]:
    lines = ["| " + " | ".join(header) + " |", "|" + "---|" * len(header)]
    lines += ["| " + " | ".join(row) + " |" for row in rows]
    return lines + [""]


def write_report(path: Path, manifest: dict, results: dict) -> None:
    """Deterministic Markdown: no timestamps, sorted iteration."""
    source = manifest["source"]
    sizes = {entry["variant"]: entry["bytes"] for entry in manifest["files"]}
    check = results["preprocessing"]
    lines = [
        "# Disease classifier selection and conversion, December 2026",
        "",
        "Generated by `verify.py`. All accuracy figures are **indicative, not a",
        "quality claim** (conflict C16): PlantVillage is lab photography, and the",
        "model was trained on an augmented copy of it, so none of these images is",
        "unseen. The holdout is held out from int8 calibration only.",
        "",
        "## Model",
        "",
        *table(
            ["Item", "Value"],
            [
                ["Model ID", f"`{manifest['modelId']}`"],
                ["Source", source["url"]],
                ["Revision", f"`{source['revision']}`"],
                ["Licence", source["licence"]],
                ["Retrieved", source["retrievedAt"]],
                ["int8 size", f"{sizes['int8']:,} bytes"],
                ["float32 size", f"{sizes['float32']:,} bytes"],
                ["Output", "logits over 38 classes, 15 used"],
            ],
        ),
        "## Change to the published graph",
        "",
        "The published file calls `random_flip`, `random_rotation` and",
        "`random_zoom` with `training=True`, so they also run at inference.",
        (
            "Two runs of the published model on the same check images gave "
            f"{'different' if results['publishedIsRandom'] else 'equal'} outputs."
        ),
        "Conversion starts after those layers; the weights are unchanged.",
        '"Original" below means this deterministic Keras model.',
        "",
        "## Preprocessing check (original Keras model)",
        "",
        *table(
            ["Resize", "Top-1 matches folder label"],
            [
                [name, f"{result['correct']} / {results['checkImages']}"]
                for name, result in check.items()
            ],
        ),
        f"The manifest records `{RESIZE_METHOD}`, antialiased, no crop.",
        "",
        "## Conversion agreement (top-1, all 38 classes)",
        "",
        f"Holdout: {results['holdoutImages']} images.",
        "",
        *table(
            ["Comparison", "Agreement", "Threshold"],
            [
                [
                    "Original vs float32",
                    percent(results["floatAgreement"]),
                    percent(FLOAT_THRESHOLD),
                ],
                [
                    "float32 vs int8",
                    percent(results["int8Agreement"]),
                    percent(INT8_THRESHOLD),
                ],
            ],
        ),
        "## Accuracy after crop masking",
        "",
        *table(
            ["Crop", "Images", "Original", "float32", "int8"],
            results["cropRows"],
        ),
        "Per class:",
        "",
        *table(
            ["Class", "Images", "Original", "float32", "int8"],
            results["classRows"],
        ),
        (
            "int8 accuracy without crop masking, over all 38 classes: "
            f"{percent(results['unmaskedInt8'])}."
        ),
        "",
        "## Field photos",
        "",
        "Not measured: PlantDoc was not downloaded. There is no field-photo figure",
        "for this model.",
        "",
    ]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines), encoding="utf-8", newline="\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, required=True, help="downloaded .keras")
    parser.add_argument("--dataset-root", type=Path, required=True)
    parser.add_argument("--ontology", type=Path, required=True)
    parser.add_argument("--artifacts-dir", type=Path, required=True)
    parser.add_argument("--labels", type=Path, default=HERE / "labels.json")
    parser.add_argument("--lists-dir", type=Path, default=HERE / "file_lists")
    parser.add_argument("--manifest", type=Path, default=HERE / "manifest.json")
    parser.add_argument(
        "--report", type=Path, default=HERE / "reports" / "selection-2026-12.md"
    )
    args = parser.parse_args()

    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    catalogue = json.loads(args.labels.read_text(encoding="utf-8"))
    crops = load_visual_crops(args.ontology)
    check_manifest(manifest, args.artifacts_dir)

    published = load_source_model(args.model, catalogue["source"])
    original, stripped = inference_models(published)
    files = {entry["variant"]: entry["file"] for entry in manifest["files"]}
    float_model = LiteRtModel(args.artifacts_dir / files["float32"])
    int8_model = LiteRtModel(args.artifacts_dir / files["int8"])

    check_paths = read_list(args.lists_dir / "preprocess_check.txt")
    preprocessing = evaluate_preprocessing(
        original, check_paths, args.dataset_root, manifest
    )
    for resize, result in preprocessing.items():
        print(f"check ({resize}): {result['correct']}/{len(check_paths)}")
        for miss in result["wrong"]:
            print(f"  {miss}")

    batch = np.concatenate(
        [load_image(args.dataset_root / path) for path in check_paths]
    )
    published_is_random = not np.allclose(
        published.predict(batch, verbose=0), published.predict(batch, verbose=0)
    )

    paths = read_list(args.lists_dir / "holdout.txt")
    logits: dict[str, list[np.ndarray]] = {"original": [], "float32": [], "int8": []}
    for relative in paths:
        image = load_image(args.dataset_root / relative)
        logits["original"].append(stripped.predict(image, verbose=0)[0])
        logits["float32"].append(float_model(image))
        logits["int8"].append(int8_model(image))
    stacked = {name: np.stack(rows) for name, rows in logits.items()}

    predictions = {
        name: masked_predictions(rows, paths, manifest, crops)
        for name, rows in stacked.items()
    }

    def row(name: str, keep) -> list[str]:
        count = sum(keep(label_of(path)) for path in paths)
        scores = [percent(accuracy(predictions[m], paths, keep)) for m in stacked]
        return [name, str(count), *scores]

    mapping = manifest["labelToVisualLabel"]
    int8_top = stacked["int8"].argmax(axis=1)
    results = {
        "publishedIsRandom": published_is_random,
        "preprocessing": preprocessing,
        "checkImages": len(check_paths),
        "holdoutImages": len(paths),
        "floatAgreement": agreement(stacked["original"], stacked["float32"]),
        "int8Agreement": agreement(stacked["float32"], stacked["int8"]),
        "cropRows": [
            row(crop, lambda label, crop=crop: crops[label] == crop) for crop in CROPS
        ],
        "classRows": [
            row(f"`{pv}`", lambda label, pv=pv: label == pv) for pv in sorted(crops)
        ],
        "unmaskedInt8": float(
            np.mean(
                [
                    mapping.get(manifest["labels"][top]) == label_of(path)
                    for top, path in zip(int8_top, paths, strict=True)
                ]
            )
        ),
    }
    write_report(args.report, manifest, results)

    print(f"original vs float32: {percent(results['floatAgreement'])}")
    print(f"float32 vs int8:     {percent(results['int8Agreement'])}")
    for crop_row in results["cropRows"]:
        print("masked accuracy " + " | ".join(crop_row))

    failures = []
    if preprocessing[RESIZE_METHOD]["correct"] != len(check_paths):
        failures.append("original model misses preprocessing check images")
    if results["floatAgreement"] < FLOAT_THRESHOLD:
        failures.append("original vs float32 agreement below threshold")
    if results["int8Agreement"] < INT8_THRESHOLD:
        failures.append("float32 vs int8 agreement below threshold")
    for failure in failures:
        print(f"FAIL: {failure}", file=sys.stderr)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
