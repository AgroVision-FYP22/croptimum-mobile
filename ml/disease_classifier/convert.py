"""Convert the public Keras classifier to LiteRT and write the manifest."""

from __future__ import annotations

import argparse
import json
import os
import tempfile
from pathlib import Path

# With oneDNN, one image through Keras can take seconds. Set before TF loads.
os.environ.setdefault("TF_ENABLE_ONEDNN_OPTS", "0")

import keras
import numpy as np
import tensorflow as tf
from ai_edge_litert.interpreter import Interpreter

from common import (
    INPUT_SIZE,
    LOG_PROBABILITY_TOLERANCE,
    RESIZE_METHOD,
    check_ontology,
    compare_predictions,
    comparison_paths,
    load_image,
    load_visual_crops,
    map_labels,
    preprocessing_hash,
    read_list,
    sha256_file,
    tensor_quantisation,
)

HERE = Path(__file__).resolve().parent
MODEL_ID = "plantvillage-mobilenetv2-rarfileexe"
MODEL_VERSION = "1"
FILES = {"int8": "disease_int8.tflite", "float32": "disease_f32.tflite"}
# The published graph calls these with `training=True`, so they run at inference.
AUGMENTATION = ["random_flip", "random_rotation", "random_zoom"]


def load_source_model(path: Path, source: dict) -> keras.Model:
    """Load the downloaded model after checking it is the recorded file."""
    actual = sha256_file(path)
    if actual != source["modelSha256"]:
        raise ValueError(f"model SHA-256 is {actual}, not the recorded one")
    # safe_mode refuses Lambda layers, so loading runs no code from the file.
    return keras.models.load_model(path, compile=False, safe_mode=True)


def inference_models(model: keras.Model) -> tuple[keras.Model, keras.Model]:
    """Rebuild the network for inference, keeping every weight.

    The rebuild leaves out the three random augmentation layers and Dropout
    (inactive at inference), and replaces the divide/subtract ops with an
    equivalent Rescaling layer. Returns it twice: with softmax output, and with
    logits output (no softmax).
    """
    random_layers = [
        layer.name
        for layer in model.layers
        if type(layer).__name__.startswith("Random")
    ]
    if random_layers != AUGMENTATION:
        raise ValueError(f"unexpected random layers: {random_layers}")
    backbone, pool, dropout, head = model.layers[-4:]
    if not isinstance(dropout, keras.layers.Dropout):
        raise TypeError(f"expected Dropout before the head, got {dropout.name}")
    if (
        not isinstance(head, keras.layers.Dense)
        or head.activation.__name__ != "softmax"
    ):
        raise ValueError("expected a final Dense softmax layer")

    inputs = keras.Input(shape=(INPUT_SIZE, INPUT_SIZE, 3), name="image")
    rescaled = keras.layers.Rescaling(1 / 127.5, offset=-1.0)(inputs)
    logits = keras.layers.Dense(head.units, name="logits")
    # The saved backbone returns a one-element list.
    [features] = keras.tree.flatten(backbone(rescaled, training=False))
    scores = logits(pool(features))
    logits.set_weights(head.get_weights())
    probabilities = keras.layers.Softmax()(scores)

    return keras.Model(inputs, probabilities), keras.Model(inputs, scores)


def without_augmentation(published: keras.Model) -> keras.Model:
    """The published graph itself, with its random layers called as at inference."""

    def call(layer, *args, **kwargs):
        if layer.name in AUGMENTATION:
            kwargs["training"] = False
        return layer(*args, **kwargs)

    return keras.models.clone_model(
        published, clone_function=lambda layer: layer, call_function=call
    )


def check_against_published(
    published: keras.Model, rebuilt: keras.Model, dataset_root: Path, holdout: list[str]
) -> dict:
    """Compare the rebuilt and published graphs on real holdout images.

    Raises unless every top-1 matches and no log-probability differs by more
    than the tolerance.
    """
    paths = comparison_paths(holdout)
    images = np.concatenate([load_image(dataset_root / path) for path in paths])
    reference = without_augmentation(published)
    expected = np.asarray(reference(images, training=False))
    if not np.array_equal(expected, np.asarray(reference(images, training=False))):
        raise ValueError("augmentation is still active in the reference model")
    result = compare_predictions(expected, np.asarray(rebuilt(images, training=False)))
    if result["sameTop1"] != len(paths):
        raise ValueError(f"rebuilt model changes top-1: {result}")
    if result["maxLogDifference"] > LOG_PROBABILITY_TOLERANCE:
        raise ValueError(f"rebuilt model differs from the published one: {result}")
    return result


def convert(saved_model: str, representative: list[Path] | None) -> bytes:
    """Float32 when `representative` is None, otherwise full-integer int8."""
    converter = tf.lite.TFLiteConverter.from_saved_model(saved_model)
    if representative is not None:

        def dataset():
            for path in representative:
                yield [load_image(path)]

        converter.optimizations = [tf.lite.Optimize.DEFAULT]
        converter.representative_dataset = dataset
        converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
        converter.inference_input_type = tf.int8
        converter.inference_output_type = tf.int8
    return converter.convert()


def build_manifest(
    source: dict,
    label_map_source: dict,
    retrieved_at: str,
    labels: list[str],
    label_to_visual: dict[str, str],
    artifacts_dir: Path,
) -> dict:
    """The manifest M08 reads, describing the files as they are on disk."""
    interpreter = Interpreter(model_path=str(artifacts_dir / FILES["int8"]))
    interpreter.allocate_tensors()
    tensors = tensor_quantisation(interpreter)
    expected_input = [1, INPUT_SIZE, INPUT_SIZE, 3]
    if tensors["input"]["shape"] != expected_input:
        raise ValueError(f"int8 input shape is {tensors['input']['shape']}")
    if tensors["output"]["shape"] != [1, len(labels)]:
        raise ValueError(f"int8 output shape is {tensors['output']['shape']}")
    for side in ("input", "output"):
        if tensors[side]["dtype"] != "int8":
            raise ValueError(f"int8 {side} is {tensors[side]['dtype']}")

    input_spec = {
        "width": INPUT_SIZE,
        "height": INPUT_SIZE,
        "channels": 3,
        "colourOrder": "rgb",
        "resize": RESIZE_METHOD,
        "antialias": True,
        "crop": "none",
        "dtype": "int8",
        "scale": tensors["input"]["scale"],
        "zeroPoint": tensors["input"]["zeroPoint"],
        # The model rescales to [-1, 1] itself, so it takes raw 0..255 values.
        "mean": [0, 0, 0],
        "std": [1, 1, 1],
    }
    return {
        "modelId": MODEL_ID,
        "modelVersion": MODEL_VERSION,
        "source": {
            "url": source["url"],
            "revision": source["revision"],
            "sha256": source["modelSha256"],
            "licence": source["licence"],
            "retrievedAt": retrieved_at,
        },
        "files": [
            {
                "variant": variant,
                "file": name,
                "bytes": (artifacts_dir / name).stat().st_size,
                "sha256": sha256_file(artifacts_dir / name),
            }
            for variant, name in FILES.items()
        ],
        "input": input_spec,
        "output": {
            "dtype": "int8",
            "scale": tensors["output"]["scale"],
            "zeroPoint": tensors["output"]["zeroPoint"],
            "activation": "logits",
        },
        "labels": labels,
        "labelToVisualLabel": label_to_visual,
        "labelMapSource": label_map_source,
        "preprocessingHash": preprocessing_hash(input_spec),
        "calibrated": False,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, required=True, help="downloaded .keras")
    parser.add_argument("--dataset-root", type=Path, required=True)
    parser.add_argument("--ontology", type=Path, required=True)
    parser.add_argument("--artifacts-dir", type=Path, required=True)
    parser.add_argument("--retrieved-at", required=True, help="download date")
    parser.add_argument("--labels", type=Path, default=HERE / "labels.json")
    parser.add_argument("--lists-dir", type=Path, default=HERE / "file_lists")
    parser.add_argument("--manifest", type=Path, default=HERE / "manifest.json")
    args = parser.parse_args()

    catalogue = json.loads(args.labels.read_text(encoding="utf-8"))
    labels = catalogue["labels"]
    check_ontology(args.ontology, catalogue["labelMapSource"])
    label_to_visual = map_labels(labels, list(load_visual_crops(args.ontology)))

    published = load_source_model(args.model, catalogue["source"])
    rebuilt, model = inference_models(published)
    comparison = check_against_published(
        published,
        rebuilt,
        args.dataset_root,
        read_list(args.lists_dir / "holdout.txt"),
    )
    print(f"rebuilt vs published: {comparison}")
    if model.output_shape != (None, len(labels)):
        raise ValueError(f"model output is {model.output_shape}, labels {len(labels)}")

    representative = [
        args.dataset_root / path
        for path in read_list(args.lists_dir / "representative.txt")
    ]

    args.artifacts_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as saved_model:
        model.export(
            saved_model,
            input_signature=[
                keras.InputSpec(shape=(1, INPUT_SIZE, INPUT_SIZE, 3), dtype="float32")
            ],
        )
        for variant, data in (
            ("float32", convert(saved_model, None)),
            ("int8", convert(saved_model, representative)),
        ):
            (args.artifacts_dir / FILES[variant]).write_bytes(data)
            print(f"{FILES[variant]}: {len(data)} bytes")

    manifest = build_manifest(
        catalogue["source"],
        catalogue["labelMapSource"],
        args.retrieved_at,
        labels,
        label_to_visual,
        args.artifacts_dir,
    )
    args.manifest.write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n"
    )
    print(f"manifest: {args.manifest}")


if __name__ == "__main__":
    main()
