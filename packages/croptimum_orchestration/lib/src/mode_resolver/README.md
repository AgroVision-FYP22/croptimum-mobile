# Mode Resolver

`ModeResolver` runs before planning. It evaluates a timestamped `ModeCapabilities` snapshot against the request profile, user preference and explicit cloud/data permissions. It returns a `ResolvedTurn` with one fixed coordinator and the exact allowed execution sites, `ModeNeedsConsent` when a fixed preference is infeasible but alternatives are possible, or `ModeInfeasible` when no permitted mode can serve the request.

Fixed Mobile, Hybrid and Cloud preferences are honored when feasible. A fixed preference is never silently changed. Alternatives are ordered Mobile, Hybrid, then Cloud, which puts the least-disclosing available mode first. An explicit Automatic preference uses the methodology's Hybrid, Cloud, Mobile order. Cloud use still requires the cloud authorization and each applicable image, location and crop-context permission.

The preflight snapshot covers coordinator/planner readiness, broad request capabilities and structured operation IDs. It is not an Agent Registry and does not establish per-task implementation availability. Placement rechecks candidate compatibility and live conditions after planning. The snapshot must be refreshed when stale; the resolver does not probe networks or allocate device resources.

Keep the resolved mode and coordinator fixed for the turn lifetime. Connectivity changes and task failures are handled by the phone-owned workflow and its selected placement policy; they do not transfer ownership to the cloud coordinator.
