# Cloud Bridge and synchronization

Section B describes what the mobile bridge implements today: `POST /edge/tasks` and sign-in. A client for `POST /edge/plans` is also built, for a route the server does not have yet ([placement messages](placement-messages.md)). Section A and the parts of section C about sync are design notes that are not built. See the [Cloud Bridge package guide](../../packages/croptimum_cloud_bridge/README.md) and the [Executor guide](../../packages/croptimum_orchestration/lib/src/workflow_executor/README.md) for the handling of unresolved remote outcomes.

Use one authenticated backend gateway. Never call the engine, its evaluation route or its checkpoint store directly from the app. The **whole-turn** API and the **task** API have different ownership and retry guarantees.

## A. Current server-owned chat

Based on `product-agrovision/backend/src/api/routes/chat_routes.py`, `api/schemas/chat_schemas.py`, `api/dependencies.py`, `services/chat_service.py` and `clients/agentic_engine_client.py`.

| Step | Gateway interaction |
|---|---|
| Session | `POST /chat/sessions` with optional owned `farm_field_id`. Retain returned session UUID. An expired session is history only. |
| Photo | With permission, `POST /chat/images` for one JPEG, PNG or WebP up to 5 MiB. Use returned `url` as `image_url`. |
| Turn | `POST /chat/sessions/{id}/messages` with `{message,image_url?,correction_target?}` or send that object plus `type:"send"` over `/chat/sessions/{id}/ws`. One outstanding send per connection. |
| Progress | WebSocket `progress` carries `reasoning_graph`. Continue listening until `turn` with session, user and assistant messages or `error` with detail and optional code. Never complete the pending call on progress. Engine NDJSON stays internal. |
| History | `GET /chat/sessions/{id}/messages` and `GET /chat/sessions/{id}/messages/{message_id}/reasoning`. Only public fields and known step IDs are usable. A correction targets a specialist of the latest answer. HTTP 409 or `correction_rejected` ends that request. |

The server can finish a turn after the socket disconnects. Mirror `pending → sending → receiving → completed | rejected | unknown`, allowing immediate terminal replies from sending. On a lost reply, timeout or process death after send, enter unknown and refresh the transcript. Reconcile only when identity is unambiguous. Otherwise show pending confirmation and let the user inspect the conversation. No automatic resubmission or local takeover. A local cancel can stop waiting, without guaranteeing server cancellation. Whole-turn status by client ID would require a backend extension.

Cloud Judge owns final text. The backend stores the public reasoning graph and a private audit snapshot separately. It currently drops the engine's top-level citations from the chat message contract. Display only returned provenance. Add a citation column and response mapping in the cloud repo before claiming end-to-end citation parity. Never expose `state_snapshot` to reconstruct citations.

## B. Phone-owned tasks: `POST /edge/tasks`

A delegated task is one bounded, read-only specialist operation. The phone still plans, schedules, synthesizes, judges and finalizes. The server side is defined in `product-agrovision` (`shared/src/agrovision_shared/edge_handle/wire.py`, `backend/src/api/routes/edge_routes.py`); at the time of writing it is on the branch `feat/edge-cloud-handover`, so it is not assumed to be deployed. The phone client is `CloudTaskRunner`. The app uses it for `weather.forecast`, `disease.identify` and `disease.lookup` in a hybrid turn ([ADR 0022](../decisions/0022-cloud-tasks.md)).

**Request.** Bearer token. The body is a `TaskRequest` ([runtime contracts](runtime.md)) with `site: cloud`, as `application/json`, or as `multipart/form-data` with the JSON in the field `request` and each photo as a file part (at most 2 photos of 5 MiB). A photo is matched to its `ArtifactRef` by size, type and SHA-256. There is no version envelope and no `Idempotency-Key` header: `correlation.requestId` identifies the request.

**Reply.** The request is answered synchronously with 200 and a `TaskResult`; a task that could not be done is `failed` or `cancelled` with a typed error. `findings` carry what was found; `payload` may be absent. The result's correlation must equal the request's.

| HTTP status | Phone's failure code |
|---|---|
| 400, 413 | `invalidInput` |
| 401 | refresh once and resend, then `auth` |
| 403 | `denied` (includes missing AI-processing consent) |
| 409 (request id reused for a different request) | `conflict` |
| 429 | `rateLimited`, with `Retry-After` |
| 503 and other 5xx | `unavailable`, retryable |
| anything else, or an unreadable 200 | `badResult` |

**Resends.** The gateway replays its answer for a repeated request id and ignores `deadlineAt` when comparing, so the phone resends after a dropped connection (same bytes, once) and, once, after an early `timeout` when the reply's `Date` header shows that the phone's clock is wrong. One run sends at most 3 requests. It waits about 1 s past the deadline so that the server's own timeout arrives.

### Writing the answer: `POST /edge/finalizations`

The phone client is `CloudFinalizationClient` ([ADR 0023](../decisions/0023-cloud-written-answers.md)). The body is `v` 1, `turnId`, `revision`, `requestId` (new for each revision, kept on a resend), `question`, `locale`, `deadlineAt`, `revisionsLeft` and 1 to 8 `tasks`, each with `taskId`, `op`, `dependsOn`, `inputs` and either `result` or `gap`. Sending follows the same rules as a task.

A reply is accepted only when `v`, `turnId`, `revision` and `requestId` are the request's, it has exactly one of a decision or an error, the content matches the decision (`pass`: `finalText` of at most 20 000 characters, with `citations` and `partial`; `revise`: `taskIdsToRevise` among those sent, while a revision remains; `abstain`: `safeReason`). Unknown fields are ignored. An error or a refused reply leaves the writing to the phone.

**One part alone, for development** ([ADR 0024](../decisions/0024-choose-synthesizer-and-judge-site.md)). `writeDraft` adds `stage: "write"` and accepts only `unjudgedDraft` with `unjudgedDraftCited` (the same text with fact markers) and no decision. `judgeDraft` adds `stage: "judge"` and `draft`, and accepts a `pass` or an `abstain`, with the developer's `judgeNote`. A server refuses both with `unsupported` and the field `stage` unless `EDGE_SPLIT_FINALIZATION_ENABLED` is on; an older one answers 400. `finalize` never accepts a draft. The server side is on the branch `feat/edge-split-finalization`.

**Not built** on the phone: a capability catalogue, status polling, remote cancel (closing the connection only stops the phone waiting), and history sync.

### Sign-in

The app has accounts only when built with `--dart-define=CROPTIMUM_BACKEND_URL=...` (https, or http to `localhost`, `127.0.0.1`, `[::1]` or `10.0.2.2`).

| Route | Body | Notes |
|---|---|---|
| `POST /auth/login` | OAuth2 form, `username` is the email | 401 wrong credentials |
| `POST /auth/register` | JSON with `first_name`, `last_name`, `email`, `password`, optional `phone`, and `accept_terms`, `confirm_age`, `consent_ai_processing` all true | 201; 409 email used. No `role`: the server default is farmer |
| `POST /auth/refresh`, `/auth/logout` | JSON `refresh_token` | The refresh token changes at every refresh |
| `GET /auth/me` | | `terms_current` false means the consents are needed |
| `POST /auth/me/consents` | JSON, the three consents | Sent only when the farmer ticks them |

Only the refresh token is stored, encrypted and excluded from Android backups. One refresh runs at a time. Offline or a 5xx keeps the sign-in; only a 401 ends it. A refresh is not resent after a dropped connection, so if the server had already rotated the token, the next refresh ends the sign-in. A 403 with `code: consent_required` on a task marks the account as needing consent.

## C. Privacy, continuity and synchronization

Built parts are those section B describes: the client strips photo metadata, rounds positions to two decimals, keeps tokens and content out of failure text and writes no logs.

- Use `/auth/login`, `/auth/refresh` and `/auth/logout`. Send bearer credentials in headers, including the WebSocket handshake. Protect refresh credentials in platform secure storage, replace tokens together after refresh and clear them on logout. No tokens in logs or URLs. Reauthenticate on failed refresh. Device-only guest records stay private until an explicit account import.
- Track permission per data class, destination and purpose. Remove photo metadata, omit unneeded location and field identifiers, send no chat history by default and avoid raw prompts in telemetry. Recheck permissions on retry and sync. Remote execution consent and history synchronization consent are independent.
- Keep phone-coordinated sessions local or hybrid while their context is absent from the server. Use a separate cloud session or explicit new branch for a change of owner between turns. A synced transcript is insufficient for trusted worker reuse. Crossing modes never imports a private checkpoint. Do not offer local corrections on a cloud answer without validated dependency records.
- A consented outbox writes the approved projection with the terminal transaction. Send in parent-before-child order using a stable operation ID. On acknowledgement advance the server version once. On 409 preserve both branches and ask which to continue. Deletion and access revocation win over stale uploads. Back off 5 s, 30 s, 2 min, 10 min and then pause for user review. Stop on logout. Label device-originated material and never imply independent server verification.
- No server adapter, migration or deployment is included in the mobile design. The first backend increment is a read-only forecast task with a durable status lookup. Test failure after server completion but before delivery before adding remote image analysis.
