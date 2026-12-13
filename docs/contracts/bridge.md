# Cloud Bridge and synchronization

**Earlier proposal.** The existing chat routes are a source reference. The new task and sync routes below are design candidates. See the [Cloud Bridge package guide](../../packages/croptimum_cloud_bridge/README.md) and the [Executor guide](../../packages/croptimum_orchestration/lib/src/workflow_executor/README.md) for the current handling of unresolved remote outcomes.

Use one authenticated backend gateway. Never call the engine, its evaluation route or its checkpoint store directly from the app. The existing **whole-turn** API and the proposed **task** API have different ownership and retry guarantees. Feature flags for delegation and sync default off until server contract tests pass.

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

## B. Proposed phone-owned task protocol

**These routes are new work in the cloud repository.** A delegated task is one bounded, read-only specialist operation. The phone still plans, schedules, synthesizes, judges and finalizes. Do not tunnel requests through chat. The gateway maps a mobile session to the authenticated account for authorization without creating a LangGraph conversation. A local UUID is correlation data, never proof of ownership.

| Gateway route | v1 contract |
|---|---|
| `GET /v1/capabilities` | Return `{v,expiresAt,implementations:AgentCapabilities[],limits}`. Match a compiled allowlist. Missing, expired or incompatible catalog disables delegation. |
| `POST /v1/artifacts` | Authorized multipart upload of a sanitized image plus digest and operation ID. Return `{id,sha256,mime,bytes,expiresAt}`. Private owner-scoped handle, 15-minute pilot TTL. Recheck digest before use. |
| `POST /v1/tasks` | Header `Idempotency-Key: <requestId>`. Body `{v:1,policyVersion,request:TaskRequest}` per [runtime contracts](runtime.md). Return 202 `{requestId,state,nextPollMs}` or 200 `{requestId,state,result:TaskResult}`. |
| `GET /v1/tasks/{requestId}` | Return same representation. States queued, running, succeeded, failed or cancelled. Terminal states always include the typed result. |
| `DELETE /v1/tasks/{requestId}` | Best-effort cancel. Return the current status, including an already finished outcome. Never assume cancellation erased work. |
| `POST /v1/sync/turns` | Consented public record `{v,operationId,sessionId,turnId,revision,parentId?,baseVersion,question,answer,citations,steps,origin}`. Return `{operationId,serverVersion}` or 409. No graph execution. |

1. Route → service → repository/client. Gateway authenticates, checks operation scope, attachment ownership, payload size, rate limit, expiry, input digest and contract. Persist a unique account/request ID with canonical body digest before execution. Same key and body returns recorded status. Changed body returns 409. Keep status and deduplication for at least 24 h in the pilot. An expired key is unresolved, never proof of nonexecution.
2. The backend calls an internal engine adapter for exactly one registry operation. Map `requestId → AgentRequest.request_id`, prefix of `op → target`, allowlisted intent and a bounded subquestion from declared inputs. Map the scoped photo, limited field context and declared peer values explicitly. Reject an operation the cloud implementation cannot faithfully restrict. Never run the whole graph, change checkpoint history or trigger a product write.
3. Map `AgentResult.source/status/payload_type` and worker-specific fields to the declared tag. Require source evidence and coverage. For example, one matching daily forecast becomes `Forecast`, with issue and validity supplied by the source adapter. A weather payload lacking dates or units cannot substantiate current conditions. A peer request becomes a gap. Strip private notes, drafts, internal tool traces, prompts and unapproved fields. Validate again on the phone before acceptance.
4. Use HTTPS/WSS, a 5 s connection timeout and the remaining task deadline. Poll after 1, 2, then at most every 5 s, respecting longer server delays. Read-only polling does not mint attempts. On disconnect, continue independent tasks, then query status using the same ID. Retransmit identical bytes at most once while the deduplication window is valid. A new compatible local attempt requires a fenced remote attempt, remaining budget and permission. The same invocation has at most one accepted result.
5. Map 400/422 to invalid input, 401 to one shared refresh, 403 to denied, 404 to unavailable or unknown status, 409 to conflict, 413 to invalid size, 429 to rate limiting and 5xx to transient unavailability. For an ambiguous POST consult status first. Invalid correlation, evidence, site, model identity or payload never becomes a successful result.

## C. Privacy, continuity and synchronization

- Use `/auth/login`, `/auth/refresh` and `/auth/logout`. Send bearer credentials in headers, including the WebSocket handshake. Protect refresh credentials in platform secure storage, replace tokens together after refresh and clear them on logout. No tokens in logs or URLs. Reauthenticate on failed refresh. Device-only guest records stay private until an explicit account import.
- Track permission per data class, destination and purpose. Remove photo metadata, omit unneeded location and field identifiers, send no chat history by default and avoid raw prompts in telemetry. Recheck permissions on retry and sync. Remote execution consent and history synchronization consent are independent.
- Keep phone-coordinated sessions local or hybrid while their context is absent from the server. Use a separate cloud session or explicit new branch for a change of owner between turns. A synced transcript is insufficient for trusted worker reuse. Crossing modes never imports a private checkpoint. Do not offer local corrections on a cloud answer without validated dependency records.
- A consented outbox writes the approved projection with the terminal transaction. Send in parent-before-child order using a stable operation ID. On acknowledgement advance the server version once. On 409 preserve both branches and ask which to continue. Deletion and access revocation win over stale uploads. Back off 5 s, 30 s, 2 min, 10 min and then pause for user review. Stop on logout. Label device-originated material and never imply independent server verification.
- No server adapter, migration or deployment is included in the mobile design. The first backend increment is a read-only forecast task with a durable status lookup. Test failure after server completion but before delivery before adding remote image analysis.
