"""Tests for the TensorFlow-free helpers, on synthetic data only."""

import hashlib
import json
from pathlib import Path

import numpy as np
import pytest
from PIL import Image

from common import (
    canonical_json,
    dequantise,
    label_of,
    load_image,
    load_visual_crops,
    map_labels,
    masked_probabilities,
    preprocessing_hash,
    quantise,
    read_list,
    sha256_file,
)

HERE = Path(__file__).resolve().parent.parent


def test_maps_labels_ignoring_case_only():
    mapping = map_labels(["Tomato___Healthy", "Apple___Healthy"], ["Tomato___healthy"])

    assert mapping == {"Tomato___Healthy": "Tomato___healthy"}


def test_rejects_a_model_that_misses_a_visual_class():
    with pytest.raises(ValueError, match="does not cover"):
        map_labels(["Tomato___Healthy"], ["Potato___healthy"])


def test_does_not_normalise_punctuation_in_labels():
    with pytest.raises(ValueError, match="does not cover"):
        map_labels(["Pepper__bell___healthy"], ["Pepper,_bell___healthy"])


def test_rejects_ambiguous_model_labels():
    with pytest.raises(ValueError, match="ambiguous"):
        map_labels(["A___Healthy", "A___healthy"], ["A___healthy"])


def test_reads_visual_classes_from_the_ontology(tmp_path):
    ontology = tmp_path / "diseases.yaml"
    ontology.write_text(
        "- {disease_id: X, crop: tomato, has_visual_class: true, pv_label: T___x}\n"
        "- {disease_id: Y, crop: potato, has_visual_class: false, pv_label: null}\n",
        encoding="utf-8",
    )

    assert load_visual_crops(ontology) == {"T___x": "tomato"}


def test_rejects_a_duplicate_pv_label(tmp_path):
    ontology = tmp_path / "diseases.yaml"
    record = "- {crop: tomato, has_visual_class: true, pv_label: T___x}\n"
    ontology.write_text(record * 2, encoding="utf-8")

    with pytest.raises(ValueError, match="duplicate"):
        load_visual_crops(ontology)


def test_canonical_json_sorts_keys_and_drops_whitespace():
    assert canonical_json({"b": [1, 2], "a": "x"}) == '{"a":"x","b":[1,2]}'


def test_canonical_json_rejects_non_finite_numbers():
    with pytest.raises(ValueError):
        canonical_json({"a": float("nan")})


def test_preprocessing_hash_ignores_key_order():
    first = preprocessing_hash({"width": 224, "crop": "none"})
    second = preprocessing_hash({"crop": "none", "width": 224})

    assert first == second
    assert first == hashlib.sha256(b'{"crop":"none","width":224}').hexdigest()


def test_loads_an_image_as_raw_rgb_at_model_size(tmp_path):
    path = tmp_path / "solid.png"
    Image.new("RGB", (300, 100), (10, 20, 30)).save(path)

    array = load_image(path)

    assert array.shape == (1, 224, 224, 3)
    assert array.dtype == np.float32
    assert array[0, 100, 100].tolist() == [10, 20, 30]


def test_applies_exif_orientation(tmp_path):
    path = tmp_path / "rotated.jpg"
    image = Image.new("RGB", (64, 64), (0, 0, 0))
    image.paste((255, 255, 255), (0, 0, 32, 64))  # left half white
    exif = Image.Exif()
    exif[0x0112] = 6  # rotate 90 degrees clockwise to display
    image.save(path, exif=exif)

    array = load_image(path)[0]

    assert array[20, 112].mean() > 200  # white is now the top half
    assert array[200, 112].mean() < 50


def test_quantises_with_clipping_and_dequantises():
    values = np.array([0.0, 100.0, 255.0, 999.0], dtype=np.float32)

    quantised = quantise(values, scale=1.0, zero_point=-128)

    assert quantised.dtype == np.int8
    assert quantised.tolist() == [-128, -28, 127, 127]
    assert dequantise(quantised, 1.0, -128).tolist() == [0, 100, 255, 255]


def test_rejects_a_non_positive_scale():
    with pytest.raises(ValueError):
        quantise(np.zeros(1), scale=0.0, zero_point=0)


def test_masked_softmax_equals_masking_a_full_softmax():
    logits = np.array([2.0, -1.0, 0.5, 3.0])
    full = np.exp(logits) / np.exp(logits).sum()

    masked = masked_probabilities(logits, [0, 2])

    assert masked == pytest.approx(full[[0, 2]] / full[[0, 2]].sum())


def test_masked_softmax_stays_finite_for_very_low_logits():
    masked = masked_probabilities(np.array([50.0, -900.0, -901.0]), [1, 2])

    assert masked.sum() == pytest.approx(1.0)
    assert masked[0] > masked[1]


def test_masked_softmax_needs_an_index():
    with pytest.raises(ValueError):
        masked_probabilities(np.zeros(3), [])


def test_reads_a_file_list_without_comments(tmp_path):
    path = tmp_path / "list.txt"
    path.write_text("# header\nA___b c/x.JPG\n\n", encoding="utf-8")

    assert read_list(path) == ["A___b c/x.JPG"]
    assert label_of("A___b c/x.JPG") == "A___b c"


def test_committed_manifest_is_consistent():
    manifest = json.loads((HERE / "manifest.json").read_text(encoding="utf-8"))
    catalogue = json.loads((HERE / "labels.json").read_text(encoding="utf-8"))

    assert manifest["labels"] == catalogue["labels"]
    assert len(manifest["labelToVisualLabel"]) == 15
    assert set(manifest["labelToVisualLabel"]) <= set(manifest["labels"])
    assert preprocessing_hash(manifest["input"]) == manifest["preprocessingHash"]
    assert manifest["calibrated"] is False


def test_hashes_a_file(tmp_path):
    path = tmp_path / "data.bin"
    path.write_bytes(b"abc")

    assert sha256_file(path) == hashlib.sha256(b"abc").hexdigest()
