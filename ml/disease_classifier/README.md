# Disease image classifier

Phase 1 uses a public CNN trained on PlantVillage, converted to LiteRT (decision D13). This folder holds the conversion and verification tools and the manifest the app's vision runtime reads. Training an own model and calibrating scores are planned (M21, M22) and not implemented.

Weights, converted models and images stay outside git.

## Chosen model

[rarfileexe/Plant-Disease-Detector](https://huggingface.co/rarfileexe/Plant-Disease-Detector), revision `b84fad67`: Keras MobileNetV2, 38 PlantVillage classes, tagged MIT. It covers all 15 visual classes; the other 23 are masked out at run time (D14).

Results are in [reports/selection-2026-12.md](reports/selection-2026-12.md). In short, on 600 PlantVillage images: float32 agrees with the original on 100.00% of top-1 answers, int8 agrees with float32 on 98.33%, and int8 accuracy after crop masking is 97.50% (tomato), 100% (potato) and 100% (capsicum). These figures are indicative only (C16): the model was trained on augmented PlantVillage, and nothing has been measured on field photos.

### Candidates considered (model cards read on 14 December 2026)

| Model | Licence on the card | Outcome |
|---|---|---|
| rarfileexe/Plant-Disease-Detector | MIT | Chosen: the only one with both a usable licence and a label list |
| ombhojane/healthyPlantsModel | `other`, no licence text | Dropped: no usable licence |
| linkanjarad/mobilenet_v2_1.0_224-plant-disease-identification | `other`, no licence text | Dropped: same reason; its weights file is identical to ombhojane's |
| Daksh159/plant-disease-mobilenetv2 | Apache-2.0 | Dropped: the label list the card names is not in the repository |

Only the chosen model's weights were downloaded, so the dropped models have no accuracy figures.

### One change to the published graph

The published file runs its random flip, rotation and zoom layers at inference (`training=True` is saved in the graph), so the same photo gives different scores each time. `convert.py` rebuilds the network without those three layers, with the same weights, and checks the result against the published layers that follow them. It also removes the final softmax, so the converted models return logits.

### Before release

- The MIT tag is the publisher's statement and has not been checked further. Confirm it, and the training data's terms, before shipping the weights.
- The images used here are a local copy of PlantVillage whose download source was not recorded. Published licences for the dataset differ (CC0 1.0 and CC BY-SA 3.0). The images are used for checks only and are not redistributed.

## Using the manifest

`manifest.json` describes the files in `--artifacts-dir`.

- **Input:** 1×224×224×3, RGB. Apply EXIF orientation, then squash the whole image to 224×224 (no crop) with antialiased bilinear resampling (Pillow `BILINEAR`, whose filter widens when shrinking).
- **Values:** `real = (pixel - mean) / std` with `pixel` in 0..255, then `q = round(real / scale) + zeroPoint`, clipped to -128..127. For this model that is `q = pixel - 128`. The model rescales to [-1, 1] itself.
- **float32 file:** takes `real` directly and returns float logits.
- **Output:** `logit = (q - zeroPoint) * scale`. Take the softmax over the requested crop's indices only; this equals a full softmax followed by masking and renormalising.
- **`preprocessingHash`:** SHA-256 of the `input` object as JSON with sorted keys, no whitespace, UTF-8.

## Commands

Python 3.11, PowerShell, run from `ml/disease_classifier`.

```powershell
uv venv --python 3.11 .venv
```

```powershell
uv pip install --python .venv\Scripts\python.exe -r requirements.txt
```

Set three paths: a PlantVillage colour dataset with one folder per class, the cloud repository's disease ontology, and a folder outside git.

```powershell
$dataset = "<path to PlantVillage>"
$ontology = "<path to diseases.yaml>"
$artifacts = "<folder outside git>"
```

Download the model (25 MB; ask before downloading). `convert.py` checks its SHA-256 against `labels.json`.

```powershell
New-Item -ItemType Directory -Force "$artifacts\download"
```

```powershell
curl.exe -L -o "$artifacts\download\model_4_mobilenet_finetuned.keras" "https://huggingface.co/rarfileexe/Plant-Disease-Detector/resolve/b84fad67ce0de5c092e0a086689d60cfcc4072ec/model_4_mobilenet_finetuned.keras"
```

Write the fixed image lists. This is only needed if they are to change.

```powershell
.venv\Scripts\python.exe make_file_lists.py --dataset-root $dataset --ontology $ontology --out-dir file_lists
```

Convert, then verify. `verify.py` writes the report and exits non-zero if a check fails.

```powershell
.venv\Scripts\python.exe convert.py --model "$artifacts\download\model_4_mobilenet_finetuned.keras" --dataset-root $dataset --ontology $ontology --artifacts-dir "$artifacts\converted" --retrieved-at 2026-12-14
```

```powershell
.venv\Scripts\python.exe verify.py --model "$artifacts\download\model_4_mobilenet_finetuned.keras" --dataset-root $dataset --ontology $ontology --artifacts-dir "$artifacts\converted"
```

Tests and lint:

```powershell
.venv\Scripts\python.exe -m pytest
```

```powershell
.venv\Scripts\ruff.exe check .
```
