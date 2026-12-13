# App features

`home/` contains the current launch screen. Group later screens and their presentation state by user journey, for example `chat/`, `plant_analysis/`, `history/`, `settings/`, `knowledge/` and `diagnostics/`.

A feature turns user actions into typed requests, observes progress and displays results, source freshness and limits. App composition supplies its dependencies. Use fake repositories to test loading, cancellation, partial evidence and abstention states while the runtime is under development.
