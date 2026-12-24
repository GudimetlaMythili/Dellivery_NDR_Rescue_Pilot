# Architecture: `ndr_rescue`

Elixir / Phoenix LiveView / PostgreSQL app running in Docker Compose. No code yet; items depending on unprobed TMS specs are marked `UNKNOWN`.

## 1. Components

OTP supervision tree (single release, DB-backed state):

- **`NdrRescue.Tms`** — HTTP client behaviour + adapter (stubbed in tests), `RateLimiter` (30 req/min token bucket, honours `Retry-After`), retry policy for 5xx.
- **`NdrRescue.Policy`** — Pure rules engine: IST slot validation, pincode check hook, STOP vs close-politely classification, confirmation gate, action allowlist, cost/metric calculations. No I/O, no LLM writes.
- **`NdrRescue.Conversations`** — State machine, message log, draft pending action, customer confirmation, ops takeover lock, language selection, PubSub broadcasts.
- **`NdrRescue.Outreach`** — `Poller` (50/page NDR list, primary ingestion), `Scheduler` (DB-backed sweep: first contact within 30 min, 1 reminder, desk escalation, pending TMS write retries), simulated chat dispatch.
- **`NdrRescue.Repo`** — PostgreSQL persistence (recommended, pending approval).
- **`NdrRescueWeb`** — LiveViews: simulated customer chat, ops desk (list, transcript, takeover/reply/resolve), metrics summary (rescued count, cost per rescued shipment). Optional webhook route only as a poll trigger.

## 2. Folder structure

- `config/` — runtime/env config (TMS URL, bearer key, phone-hash pepper, LLM flag).
- `lib/ndr_rescue/`
  - `application.ex`, `repo.ex`, `pii.ex` (HMAC phone hashing, log/AI redaction)
  - `tms/` — `client.ex` (behaviour), `http.ex`, `rate_limiter.ex`, `types.ex`
  - `policy/` — `slots.ex`, `intent.ex`, `guardrails.ex`, `pincode.ex`
  - `conversations/` — `conversation.ex`, `message.ex`, `action.ex`, `state_machine.ex`, `opt_out.ex`, `metrics.ex`
  - `outreach/` — `poller.ex`, `scheduler.ex`, `dispatcher.ex`, `templates/` (en, hi, hinglish, ta)
- `lib/ndr_rescue_web/`
  - `router.ex`, `endpoint.ex`
  - `live/chat_live.ex` (simulated customer web chat)
  - `live/desk_live/` (index, show, takeover controls, metrics)
  - `controllers/` (health check; optional webhook poll-kick)
- `priv/repo/migrations/` — database schema migrations.
- `test/` — mirrors `lib/`; uses `tms` stub adapter (never calls real TMS).

## 3. Data model (PostgreSQL)

All tables use UUID/bigint IDs and UTC timestamps (slot dates stored in IST). Raw PII is kept minimal and excluded from logs and AI calls.

- **`ndrs`** — `id`, `tms_ndr_id` (unique), `shipment_id`, `customer_phone_hash` (indexed HMAC-SHA256), `preferred_lang` (nullable: `en`/`hi`/`hinglish`/`ta`), `payment_mode` (`cod`/`prepaid`), `failed_at`, `raw_pincode`, `status` (enum), `tms_payload_meta` (`UNKNOWN` fields, no raw PII in logs), `ingested_at`.
  - Encrypted at rest or separate PII table **`ndr_contacts`**: `ndr_id` (PK), `customer_name`, `phone`, `address` (wiped/retained per retention policy; never sent to AI or logger).
- **`opt_outs`** — `customer_phone_hash` (PK), `source_ndr_id`, `tms_write_id`, `opted_out_at`. Checked before every outbound message across all shipments.
- **`conversations`** — `id`, `ndr_id` (unique), `customer_phone_hash` (indexed), `state` (enum), `lang` (`en`/`hi`/`hinglish`/`ta`/`bilingual`), `owner` (`bot`/`desk`), `assigned_operator`, `pending_action` (nullable JSON: type + params, unconfirmed), `reminder_sent_at`, `first_contact_at`, `resolved_at`, `lock_version` (optimistic locking for bot vs desk race).
- **`messages`** — `id`, `conversation_id`, `direction` (`in`/`out`), `sender` (`customer`/`bot`/`desk`), `body`, `lang`, `cost_inr` (decimal, for cost-per-rescue), `inserted_at`.
- **`tms_writes`** — `id`, `ndr_id`, `conversation_id`, `action` (`reattempt`/`address`/`payment_mode`/`rto`/`opt_out`), `payload` (redacted copy or pointer), `idempotency_key` (unique), `status` (`queued`/`in_flight`/`succeeded`/`retryable`/`failed_permanent`), `attempts`, `next_attempt_at`, `last_http_status`, `last_error_code`, `confirmed_at`.
- **`poll_cursors`** — `key` (PK), `cursor` (`UNKNOWN` format), `last_polled_at`.
- **`audit_events`** — `id`, `conversation_id`, `actor` (`bot`/`desk`/`system`), `event`, `meta` (no PII), `inserted_at`.

## 4. Conversation states

| State | Meaning | Next states |
|---|---|---|
| `pending_contact` | NDR ingested; opt-out checked | `awaiting_reply`, `opted_out`, `escalated` |
| `awaiting_reply` | Initial message sent (hi+en if no lang) | `collecting_details`, `awaiting_confirmation`, `reminded`, `opted_out`, `closed_polite`, `escalated` |
| `reminded` | One no-reply reminder sent | `collecting_details`, `awaiting_confirmation`, `opted_out`, `closed_polite`, `escalated` |
| `collecting_details` | Gathering slot, house/landmark/pincode, prepaid, or never-ordered | `awaiting_confirmation`, `opted_out`, `closed_polite`, `escalated` |
| `awaiting_confirmation` | Proposed action summarised; waiting for yes/no | `writing_tms`, `collecting_details`, `opted_out`, `closed_polite`, `escalated` |
| `writing_tms` | Confirmed action queued/in-flight to TMS | `resolved`, `escalated` (on permanent failure) |
| `escalated` | Desk owns conversation (no reply, takeover, edge case, TMS failure) | `writing_tms`, `resolved`, `opted_out`, `closed_polite` |
| `resolved` | TMS write confirmed (reattempt/address/payment_mode/rto) | terminal |
| `opted_out` | STOP received; global opt-out written | terminal |
| `closed_polite` | Abusive / "stop wasting my time"; ended politely, no opt-out | terminal |

Desk takeover sets `owner = desk` and moves state to `escalated` (unless already terminal), halting bot replies and unconfirmed writes.

## 5. NDR-to-TMS flow

```mermaid
flowchart LR
  P["Outreach.Poller (50/page)"] --> N["Upsert ndrs + ndr_contacts"]
  N --> O{"opt_outs has phone_hash?"}
  O -- yes --> SO["Mark opted_out; no message"]
  O -- no --> S["Outreach.Scheduler (<30 min)"]
  S --> C["Create conversation + send opening chat"]
  C --> R["Customer reply"]
  R --> PO["Policy: rules (+ optional LLM text assist)"]
  PO -- STOP --> OO["Immediate opt-out write + lock customer"]
  PO -- Abuse --> CL["Polite close; no opt-out"]
  PO -- Fix proposal --> CF["awaiting_confirmation"]
  CF -- Confirmed --> Q["Insert tms_writes (unique Idempotency-Key)"]
  Q --> T["Tms HTTP via RateLimiter (30/min)"]
  T -- 2xx --> RS["resolved + notify customer + update metrics"]
  T -- 429/5xx --> RT["Backoff retry (same Idempotency-Key)"]
  T -- 4xx/max retries --> ES["escalated to desk"]
```

## 6. Function contracts

All returns use `{:ok, value}` or `{:error, reason}`. No raw PII leaves `NdrRescue.Tms` / `NdrRescue.Repo` into logs or AI.

- **`tms`** (`NdrRescue.Tms`)
  - `list_ndrs(cursor)` -> `{:ok, {items, next_cursor}} | {:error, retryable | auth | unknown}` (50/page; wire format `UNKNOWN`)
  - `check_pincode(pincode)` -> `{:ok, serviceable | unserviceable} | {:error, reason}` (whether TMS provides this endpoint is `UNKNOWN`)
  - `submit_reattempt(tms_ndr_id, date_ist, slot, idempotency_key)` -> `{:ok, ack} | {:error, err}` (payload/ack `UNKNOWN`)
  - `submit_address(tms_ndr_id, house, landmark, pincode, idempotency_key)` -> `{:ok, ack} | {:error, err}` (payload/ack `UNKNOWN`)
  - `submit_payment_mode(tms_ndr_id, mode, idempotency_key)` -> `{:ok, ack} | {:error, err}` (payload/ack `UNKNOWN`)
  - `submit_rto(tms_ndr_id, reason_code, idempotency_key)` -> `{:ok, ack} | {:error, err}` (payload/ack `UNKNOWN`)
  - `submit_opt_out(tms_ndr_id, idempotency_key)` -> `{:ok, ack} | {:error, err}` (scope/payload `UNKNOWN`)
  - Error shapes: `{:rate_limited, retry_after_ms}`, `{:transient, status}`, `{:client_error, status, code}`, `{:timeout}`

- **`policy`** (`NdrRescue.Policy` — pure, deterministic)
  - `valid_slot?(date_ist, slot, now_ist)` -> `{:ok, {date_ist, slot}} | {:error, out_of_window | sunday | invalid_slot}` (today..+3 IST, no Sunday, `morning`/`afternoon`/`evening`)
  - `classify_message(text, lang, state)` -> `{:ok, intent}` (`stop`, `close_polite`, `confirm`, `reject`, `propose_slot`, `propose_address`, `propose_prepaid`, `never_ordered`, `unclear`)
  - `validate_address_fields(map)` -> `{:ok, fields} | {:error, missing_fields}` (requires house number, landmark, pincode)
  - `authorize_write(conversation, action)` -> `:ok | {:error, not_confirmed | opted_out | desk_owned | invalid_action}`
  - `opening_lang(preferred_lang)` -> `en | hi | hinglish | ta | bilingual` (`bilingual` = Hindi + English when missing)
  - `guard_reply(text)` -> `:ok | {:error, forbidden_promise}` (blocks refund/discount/free-delivery/unconfirmed-slot promises)

- **`conversations`** (`NdrRescue.Conversations`)
  - `start_for_ndr(ndr)` -> `{:ok, conv} | {:error, opted_out | exists}`
  - `handle_customer_message(conv_id, text)` -> `{:ok, conv, outbound_actions}` (checks `owner`, runs `policy`, advances state, queues `tms_writes` only on `authorize_write == :ok`)
  - `mark_reminder_sent(conv_id, now)` -> `{:ok, conv} | {:error, stale_state}`
  - `escalate(conv_id, reason)` -> `{:ok, conv}`
  - `desk_takeover(conv_id, operator)` -> `{:ok, conv}` (bumps `lock_version`, stops bot)
  - `desk_reply(conv_id, operator, text)` -> `{:ok, message} | {:error, not_owner | opted_out}`
  - `desk_propose_or_write(conv_id, operator, action, confirmed?)` -> `{:ok, write} | {:error, reason}`
  - `apply_write_result(write_id, result)` -> `{:ok, conv}`
  - `rescue_metrics(window)` -> `%{rescued_count, total_cost_inr, cost_per_rescue_inr, over_budget?}`

- **`outreach`** (`NdrRescue.Outreach`)
  - `poll_once()` -> `{:ok, ingested_count} | {:error, reason}` (calls `tms.list_ndrs`, persists, skips opted-out)
  - `dispatch_due(now)` -> `{:ok, stats}` (first contact within 30 min, 1 reminder, escalate unanswered after timeout, retry due `tms_writes`)
  - `deliver_message(conv, template_or_text)` -> `{:ok, message} | {:error, opted_out}` (checks `opt_outs` immediately before send; writes to simulated chat PubSub)

## 7. Cross-cutting handling

- **Rate limit**: Single `Tms.RateLimiter` process enforces <= 30 req/min per API key. Outbound calls request a token; on HTTP `429`, the limiter pauses globally for `Retry-After` (with small jitter). Poller yields priority to customer-confirmed `tms_writes` and `opt_out` writes.
- **Idempotency**: Every `tms_writes` row gets a deterministic `Idempotency-Key` stored before sending (e.g., hash of `ndr_id + action + canonical_params`, unique index on table). Retries always reuse the exact same key. Re-attempt slot double-booking is blocked by a unique partial constraint on active `reattempt` writes per `ndr_id`. TMS reuse window/response on duplicate key is `UNKNOWN`.
- **STOP**: `policy.classify_message` separates explicit STOP/opt-out from phrases like `"Stop wasting my time"` (`close_polite`). STOP writes `opt_outs` keyed by `customer_phone_hash` inside a DB transaction, moves all open conversations for that customer to `opted_out`, cancels pending sends, and queues `tms.submit_opt_out` immediately (no extra confirmation prompt). `outreach.deliver_message` and `desk_reply` both re-check `opt_outs` before sending.
- **PII**: Store raw name/phone/address only in `ndr_contacts`; reference customers everywhere else by `ndr_id` and `customer_phone_hash` (HMAC with env pepper). Custom Logger filter strips known PII keys/patterns. Any future hosted LLM receives only redacted conversation text and structured state — never phone, name, or address.
- **Takeover**: Optimistic locking (`lock_version`) ensures a bot reply or queued transition cannot overwrite a concurrent desk takeover. Once `owner = desk`, bot automation stops; desk still cannot bypass `opt_outs`, slot rules, or confirmation logging. All desk actions write `audit_events`.
- **Failures**:
  - `429`: respect `Retry-After`, requeue with same `Idempotency-Key`.
  - `5xx` / timeout: exponential backoff with jitter up to max attempts, then `escalated` for desk review.
  - `4xx` (non-429, e.g. invalid payload/conflict): `failed_permanent`, alert desk immediately (`audit_events` + PubSub).
  - App crash: `tms_writes` and `conversations` live in Postgres; on restart `Scheduler` resumes `queued`/`retryable` and stale `in_flight` writes with their saved `Idempotency-Key`.
  - Webhook drops: polling (50/page) is the source of truth; webhooks are optional latency hints only.

## 8. Unknown TMS formats (`UNKNOWN`)

Verify against the sandbox before implementing `tms/http.ex`:
- Endpoint paths, HTTP methods, request JSON schemas, response JSON schemas (all 5 writes + NDR list).
- NDR list pagination format (`cursor` vs `page`), sort order, and filter params (e.g. `updated_since`).
- `Idempotency-Key` header format, reuse TTL, and response code/body on duplicate replay.
- `opt-out` scope (per-shipment vs per-customer) and whether a `tms_ndr_id` is required.
- Pincode serviceability check endpoint (exists in TMS vs local/static table).
- `Retry-After` format (delta-seconds vs HTTP-date).
- Payment-link dispatch confirmation field and error codes for `payment-mode`.
- Webhook signature verification and payload schema (if enabled as a poll hint).

## 9. Decisions & open questions

- **Decisions**: Polling is authoritative over webhooks; DB-backed `Scheduler` instead of adding a job-queue library for v1; separate `ndr_contacts` table + HMAC phone hash for PII isolation and global STOP; pure `policy` module owns all write permissions (no LLM direct writes); STOP triggers immediate opt-out while booking/address/payment/RTO require explicit confirmation; `tms` behind a behaviour for zero-network tests.
- **Open questions**:
  - PostgreSQL final approval (recommended in requirements, pending sign-off).
  - Actual deadline and competition rules (public repo, AI coding tools).
  - Whether a hosted LLM will be used at all (if yes: model/cost budget vs INR 10/rescue cap and redaction test suite).
  - Reminder delay and post-reminder desk-escalation timeout (minutes) to meet the 30-min contact and <2h median resolution targets.
  - Whether RTO on "never ordered" requires an explicit confirmation step or triggers on repeated insistence alone.
  - How cost per rescued shipment is calculated (LLM tokens, infra share, desk-minute cost, messaging cost).
  - Retention window for `ndr_contacts` PII rows.
