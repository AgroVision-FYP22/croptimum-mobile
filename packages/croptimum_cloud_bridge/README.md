# Croptimum cloud bridge

The Cloud Bridge connects the mobile app to the authenticated `product-agrovision` gateway. It handles transport, sign-in and request mapping. The orchestration components handle turn ownership, placement and workflow state. The wire behaviour is in [the bridge contract](../../docs/contracts/bridge.md).

## Built

- `CloudTaskRunner`: a `TaskRunner` that sends one specialist task to `POST /edge/tasks` and returns a `TaskOutcome`. Expected problems are failed or cancelled outcomes, never exceptions.
- `CloudFinalizationClient`: sends a turn's blackboard to `POST /edge/finalizations` and returns a pass, revise or abstain decision, or throws `CloudFailure`. It checks that the reply answers the request and that its content matches the decision.
- `CloudPlanClient`: asks `POST /edge/plans` for the plan of a phone-owned turn and returns tasks, a missing input or a refusal. Only the names of the inputs are sent. The server does not have this route yet ([placement messages](../../docs/contracts/placement-messages.md)); a 404 is told apart so that the app stops asking.
- They send by the same rules: one token refresh, one resend of the same bytes after a dropped connection, a deadline corrected for the server's clock, cancellation, and one meaning for each status.
- `HttpSend` and `DartIoHttpTransport`: one exchange with a 2 MB reply limit and no redirects.
- `AuthClient`: the backend's `/auth` routes, with typed failures.
- `AccountSession`: the sign-in, over `AuthClient` and a `TokenStore` the app supplies. It is the runner's `AccessTokenSource`.
- Privacy: positions are rounded to two decimals, photo metadata (including GPS) is removed before hashing and upload, the phone's photo reference is not sent, and nothing is logged.

A JPEG's orientation is kept, written into a new EXIF block that holds nothing else.

The app supplies the `ValueCodec`s for structured inputs and result payloads (they live with the agents), a photo loader, and the implementation version it registered. The bridge depends only on `croptimum_contracts`.

## Not built

The whole-turn chat API, synchronization and transfer measurements. Placement and fallback to the phone are the app's ([ADR 0022](../../docs/decisions/0022-cloud-tasks.md)). Tests use fake transports and a loopback server; the bridge has not been run against the real backend.
