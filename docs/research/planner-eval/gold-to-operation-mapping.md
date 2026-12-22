# Planner evaluation: private label mapping and scoring

**Private.** Do not give this file, the Planner prompt or the operation catalog to dataset authors. They get only [cowork-dataset-brief.md](cowork-dataset-brief.md). The code in [`evaluation/slm/planner_eval/`](../../../evaluation/slm/planner_eval/README.md) is authoritative. No model has been measured yet.

## Needs to operations

| Need in the dataset | `shipped` catalog | `controlledSoil` catalog |
|---|---|---|
| `weather_outlook` | `weather.forecast` | `weather.forecast` |
| `pest_identification` from a photo | `pest.identify` | `pest.identify` |
| `pest_identification` from a description | none | none |
| `soil_interpretation` | none | `soil.assess`, after `weather.forecast` |
| `plant_disease_identification`, `treatment_advice`, `field_history_lookup`, `general_agronomy_knowledge` | none | none |

`pest.lookup` is offered to the Planner but cannot be planned: it requires a pest name, and no slot or operation supplies one.

Facts map to slots: `crop_known` to `crop`, `location_known` to `location`, `has_photo` to `photo`. The app fills `question` and `date` itself, so both are present in every case.

## Expected outcome

1. **Decline** when the case is marked unsupported or no need has an operation.
2. **Clarify** when the labelled missing fact is a required input of an expected operation.
3. **Dispatch** otherwise, with exactly the operations that serve the supported needs, plus any producer they consume.
4. **Unscorable** when the labelled missing fact is not an input in this catalog, or a required input is missing but not labelled. These cases are counted and left out of accuracy.

A dispatch is correct when the operations match exactly, every slot feeds the right port, and every consumed value comes from its producer.

## Known limits

- The Planner receives the current question only. Report `follow_up` cases separately, because they measure a missing input and not the model.
- The Planner binds slots, not values. The app reads the date and place from the text with fixed rules, so date and place values are not a Planner result and need their own test.
- When a need is only partly supported, the Planner has no way to report the part it left out.

## Model

The notes in `docs/architecture/components.md` name Qwen3-0.6B in a four-bit GGUF, with a 1.7B comparator. The app and the evaluation plan currently use LFM2-700M Q4_K_M. Record the chosen model in the plan before freezing. Qwen3's reasoning block is switched off through its chat template. The phone renders chat templates with a different llama.cpp function that ignores that switch, so its prompt for Qwen3 would differ. Check token parity before comparing the two.
