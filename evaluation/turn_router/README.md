# Turn router replay

Shows where the turn router sends saved questions, without a phone or the cloud.

```
python evaluation/turn_router/replay.py <questions.json>
```

`router.py` copies the logic of `TurnRouter` in `croptimum_orchestration` and reads the same settings file, `packages/croptimum_orchestration/config/turn_router.v1.json`. `test/fixtures/turn_router_cases.json` in that package holds made-up sentences that both must answer the same. The copy leaves out the safety checks and network delay, and it counts places from the app's name lists more simply than the app does.

See [ADR 0019](../../docs/decisions/0019-turn-router.md).
