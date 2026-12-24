# ADR 0016: the app uses the weather and disease agents only

Status: implemented. Date: 24 December 2026.

## Decision

1. **The app registers weather and disease.** The pest and soil agents, their packages and their tests stay in the repository, but the running app does not use them and has no Pest screen.
2. **The Planner's list is `appOperations`** in `assistant_composition.dart`: `weather.forecast`, `disease.identify` and `disease.lookup`. It does not depend on which files are installed. `declaredOperations` in `croptimum_agents` is unchanged, because the earlier Planner measurements use it.
3. **Crop names no longer need the soil pack.** The app reads tomato, potato and capsicum, and recognises other crops so that it can say they are not covered.
4. **Builds leave out the Pest bundle** unless `includePestBundle=true` is given. A release build no longer needs it.

## Consequences

- **This changes the Planner's prompt.** Planner v1 was measured with a different list and never saw the disease operations. Its accuracy with this list must be measured.
- Questions about pests, soil and fertilizer are declined.
- ADR 0014 made the disease lines depend on the installed pack. In the app they are now always listed.
