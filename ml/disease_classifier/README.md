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

### Changes to the published graph

The published file runs its random flip, rotation and zoom layers at inference (`training=True` is saved in the graph), so the same photo gives different scores each time. `convert.py` rebuilds the network with the same weights. The rebuild:

- removes the three random augmentation layers;
- removes Dropout, which is inactive at inference (the script fails if the layer it drops is not Dropout);
- replaces the divide and subtract ops (`x / 127.5 - 1`) with an equivalent `Rescaling` layer;
- removes the final softmax, so the converted models return logits.

Both scripts compare the rebuilt model (with softmax) against the published graph with augmentation disabled, on 20 evenly spaced holdout images. Every top-1 must match, and no log-probability may differ by more than 1e-3, with probabilities floored at 1e-7.

### Label mapping

Model labels are matched to the ontology's `pv_label` ignoring letter case only, so the model's `Tomato___Healthy` maps to `Tomato___healthy`. No other normalisation is applied: a difference in spelling or punctuation fails the conversion. All 15 visual classes must match exactly one model label.

The ontology is `agentic-engine/src/agents/workers/disease_agent/data/ontology/diseases.yaml` in product-agrovision at commit `3aa33ad`, identical to `data/ontology/diseases.yaml` in croptimum-disease-agent at commit `420d05f`. Its SHA-256 (with LF line endings) is `46d31167883076929a329b4f430e68d7f03a7c43675ce48d22b554acdcff5bf6`. `labels.json` records this, the scripts refuse any other file, and the manifest carries it as `labelMapSource`. If the ontology changes, update `labels.json` and rerun both scripts.

### Images used

The committed file lists name images from a local copy of PlantVillage (colour).

- **Source:** Kaggle `abdallahalidev/plantvillage-dataset`, version 3. This is inferred, not recorded: the `kagglehub` cache in croptimum-disease-agent holds that version with its colour folder emptied, dated one minute before the local copy.
- **Licence: unknown, and it must be confirmed before release.** The sources disagree:
  - Kaggle's API tags that upload **CC BY-NC-SA 4.0**, which is non-commercial.
  - croptimum-disease-agent's plan and manifests state CC BY-SA 3.0.
  - The Mendeley record `10.17632/tywbtsjrjv.1`, which that plan calls the original, is CC0 1.0, but it is an augmented dataset published by other authors.
  - The [PlantVillage GitHub repository](https://github.com/spMohanty/PlantVillage-Dataset) README states no licence.

The images are not committed or redistributed. 200 of them calibrate the int8 model.

### Before release

- Confirm the dataset licence above.
- The MIT tag on the model is the publisher's statement and has not been checked further. Its training data (the augmented PlantVillage set) needs the same confirmation before the weights ship.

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
