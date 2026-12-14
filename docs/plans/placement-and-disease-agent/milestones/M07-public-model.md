# M07. Public model selection and conversion

**Location:** `ml/disease_classifier/` (Python) · **Depends on:** M00

## Goal

Pick a publicly available CNN trained on PlantVillage that covers the 15 visual classes (README section 5), convert it to LiteRT (TensorFlow Lite) in float and int8 form, verify the conversion, and write a manifest the app's vision runtime (M08) reads. Model weights stay outside git.

## Read first

- README decisions D13–D16 and conflict C16
- [ml README](../../../../ml/README.md)
- [components.md](../../../architecture/components.md): "Vision and language runtimes"
- [conventions.md](../conventions.md) section 8

## Candidates (from a web search on 14 December 2026; verify each)

| Model | Notes |
|---|---|
| [rarfileexe/Plant-Disease-Detector](https://huggingface.co/rarfileexe/Plant-Disease-Detector) | Keras MobileNet covering tomato, potato and pepper; easiest TFLite conversion |
| [ombhojane/healthyPlantsModel](https://huggingface.co/ombhojane/healthyPlantsModel) | Google MobileNetV2 1.0/224 fine-tuned on PlantVillage; card reports ~95.4% accuracy |
| [linkanjarad/mobilenet_v2_1.0_224-plant-disease-identification](https://huggingface.co/linkanjarad/mobilenet_v2_1.0_224-plant-disease-identification) | Related MobileNetV2 fine-tune; little documentation |
| [Daksh159/plant-disease-mobilenetv2](https://huggingface.co/Daksh159/plant-disease-mobilenetv2) | PyTorch MobileNetV2, 38 classes; check whether tomato classes are present |

## Steps

1. **Licence and provenance first.** For each candidate, read the model card and record the licence, training data and preprocessing. **Ask the user before downloading** anything. Drop candidates with no licence or a licence that forbids app distribution, and say why.
2. **Class coverage.** Load the label list in output-index order. Map each label to the ontology's `pv_label` values (exact or by a documented normalisation such as `Pepper__bell___Bacterial_spot` → `Pepper,_bell___Bacterial_spot`). A candidate must cover all 15; record extra labels (other crops) — they are masked out at run time (D14).
3. **Preprocessing.** Record input size, resize/crop method, colour order, scaling and normalisation (mean/std) exactly as the model expects. Verify by classifying 20 PlantVillage images with the original framework and checking top-1 against their folder labels.
4. **Convert** with a script `convert.py`:
   - float32 `.tflite`;
   - full-integer int8 `.tflite` with a representative dataset of 200 PlantVillage images from the 15 classes (fixed list of files, fixed seed).
5. **Verify** with `verify.py` on a held-out list of at least 300 PlantVillage images (15 classes, balanced, fixed file list):
   - top-1 agreement between original and float TFLite ≥ 99.5%;
   - top-1 agreement between float and int8 ≥ 98%;
   - accuracy after crop masking, per crop.
6. **Indicative field check.** If PlantDoc images for the three crops are available, report per-class accuracy on them. Label the result "indicative, not a quality claim" (C16).
7. **Choose** the candidate with full coverage, acceptable licence and the best masked accuracy; break ties by smaller int8 size. If none qualifies, stop and report.
8. **Manifest** `ml/disease_classifier/manifest.json` (committed):

```json
{
  "modelId": "plantvillage-mobilenetv2-<source>",
  "modelVersion": "1",
  "source": {"url": "...", "licence": "...", "retrievedAt": "2026-12-..."},
  "files": [{"variant": "int8", "file": "disease_int8.tflite", "bytes": 0, "sha256": "..."},
            {"variant": "float32", "file": "disease_f32.tflite", "bytes": 0, "sha256": "..."}],
  "input": {"width": 224, "height": 224, "channels": 3, "colourOrder": "rgb",
            "resize": "bilinear", "crop": "none", "dtype": "int8",
            "scale": 0.0, "zeroPoint": 0, "mean": [0,0,0], "std": [1,1,1]},
  "output": {"dtype": "int8", "scale": 0.0, "zeroPoint": 0, "activation": "logits|softmax"},
  "labels": ["...in output index order..."],
  "labelToVisualLabel": {"model label": "ontology pv_label"},
  "calibrated": false
}
```

The exact `input` fields must describe what the converted model really needs; the values above are placeholders. `preprocessingHash` = SHA-256 of the canonical JSON of the `input` object; add it to the manifest.

## Files

```text
ml/disease_classifier/
  README.md          # candidates, licences, chosen model, commands, results
  requirements.txt   # pinned
  convert.py, verify.py
  file_lists/representative.txt, file_lists/holdout.txt   # image paths relative to a dataset root
  manifest.json
  reports/selection-2026-12.md                            # numbers from steps 5–7
```

Weights, datasets and converted models go in a folder outside git (passed with `--artifacts-dir` and `--dataset-root`).

## Acceptance criteria

- The chosen model covers all 15 visual classes; manifest complete; hashes match the files.
- Report includes licence, conversion agreement figures and masked accuracy per crop.
- `ruff check` clean; scripts run from the README commands.

## Commits

- `feat(ml): add conversion and verification for a public disease classifier`
- `docs(ml): record disease classifier selection and results`

## Notes from implementation (14 December 2026)

- **Model:** `rarfileexe/Plant-Disease-Detector` at revision `b84fad67`, the only candidate with both a usable licence and a label list. Only its weights were downloaded.
- **Published graph:** its random flip, rotation and zoom layers run at inference (`training=True`). Conversion rebuilds the network without them or the inactive Dropout, with a `Rescaling` layer in place of the divide and subtract ops, keeping the weights. It matches the published graph, augmentation disabled, on 20 holdout images (same top-1, log-probabilities within 1e-3). "Original" in the agreement figures means the rebuilt model.
- **Logits:** the final softmax is removed, so `output.activation` is `logits`. An int8 softmax has steps of 1/256, which crop masking could reduce to all zeros.
- **Manifest additions:** `input.antialias`, `source.revision`, `source.sha256` and `labelMapSource`.
- **Label map:** labels are matched to `pv_label` ignoring letter case only. The ontology is product-agrovision's `diseases.yaml` at commit `3aa33ad` (same content as croptimum-disease-agent `420d05f`), SHA-256 `46d31167…`.
- **Dataset licence unconfirmed:** the images appear to come from Kaggle `abdallahalidev/plantvillage-dataset`, which is tagged CC BY-NC-SA 4.0 (non-commercial). Confirm before release; details in the ml README.
- **Holdout:** 600 images (40 per class). None is unseen by the model, which was trained on augmented PlantVillage.
- **PlantDoc:** step 6 was skipped at the user's choice. There is no field-photo figure. **Run the PlantDoc field-photo check before M22 calibration.**
- **For M08:** resize matters. On the 20 check images the original model scores 20/20 with antialiased bilinear and 18/20 with bicubic. The manifest means Pillow's `BILINEAR`, which differs from four-neighbour bilinear when shrinking large photos; the effect on phone photos has not been measured.
- **int8:** agreement is 98.33% against a 98% threshold. Most of the loss seen per class is tomato spider mites (100% to 92.5%, masked).
- **Desktop:** `TF_ENABLE_ONEDNN_OPTS=0` is set by the scripts; with oneDNN, one image through Keras took seconds.
- **Not done here:** the status table in the plan README is unchanged, and there is no `m07-done` tag until review.

