# TMS sandbox API — probed contract

## Method and safety notes

- Base URL: `https://d2fx6o52qv8n2b.cloudfront.net`; human-readable docs at `GET /` (`text/plain`).
- `TMS_API_KEY` was **not present** in the environment when probing. An ephemeral key was obtained from the documented `POST /v1/sandbox/tenants` endpoint and held in process memory only; it was never printed, saved, or committed. If `TMS_API_KEY` is set in another environment, the same probes apply with that key.
- Responses were processed by scripts that emit **only field names, types, HTTP status codes, header names, and structural equality booleans**. No key material and no field values from customer records were printed or saved. In the follow-up `/address` investigation, static `error.code` and `error.message` strings were recorded only after an automated check confirmed they contained no digits of pincode/phone length, no token-like strings, and none of the probe's customer identifiers, names, cities, pincodes, AWBs, or key.
- All writes were made only to fresh test NDRs created via `POST /v1/sandbox/ndr`. No seeded NDR or shipment was modified.
- Requests were spaced at least 2.5 seconds apart (at most 25 requests in any 60-second window, below the documented 30 requests/minute limit). `429` was therefore not triggered; its behaviour is recorded from the docs page only.

## Authentication and limits

- Header: `Authorization: Bearer <key>` (`str`). Required on every `/v1/*` endpoint except `POST /v1/sandbox/tenants` and `GET /`; missing key returns `401`.
- Documented limit: 30 requests/minute per key; `429` with `Retry-After`. Documented as flaky: retry `5xx`.
- Observed normal-response header names (no rate-limit headers seen): `Connection`, `Content-Type`, `Date`, `Transfer-Encoding`, `Via`, `X-Amz-Cf-Id`, `X-Amz-Cf-Pop`, `X-Cache`. Cached idempotent responses additionally include `idempotent-replay`.

## Endpoints

| Method | Path | Request body / query fields (names and types) | Success status and response body (names and types) |
| --- | --- | --- | --- |
| GET | `/` | none | `200`, `text/plain` (API docs) |
| POST | `/v1/sandbox/tenants` | `name: str` | `201`, `{api_key: str, ndr_events: int, tenant_id: str}` — `api_key` is secret; never log or store |
| GET | `/v1/ndr` | query `status: str` (`open`\|`closed`), `page: int`, `per_page: int`, `awb: str` — all optional | `200`, `{data: list[NdrItem], next_page: int\|null, page: int, per_page: int, total: int}` |
| GET | `/v1/shipments/{awb}` | path `awb: str` | `200`, `Shipment` |
| POST | `/v1/shipments/{awb}/reattempt` | `date: str` (`YYYY-MM-DD`), `slot: str` (`morning`\|`afternoon`\|`evening`), `note: str` (optional); header `Idempotency-Key: str` required | `200`, `WriteResponse` |
| POST | `/v1/shipments/{awb}/address` | `line1: str` (min 5 characters), `landmark: str` (optional), `city: str` (optional; defaults to shipment's current city), `pincode: str` (must be serviceable); header `Idempotency-Key: str` required | `200`, `WriteResponse` |
| POST | `/v1/shipments/{awb}/payment-mode` | `mode: str` (`prepaid`); header `Idempotency-Key: str` required | `200`, `WriteResponse` |
| POST | `/v1/shipments/{awb}/rto` | `reason: str`; header `Idempotency-Key: str` required | `200`, `WriteResponse` |
| POST | `/v1/shipments/{awb}/opt-out` | `{}` (empty object); header `Idempotency-Key: str` required | `200`, `WriteResponse` |
| GET | `/v1/pincodes/{pincode}` | path `pincode: str` | `200`, `{pincode: str, serviceable: bool, valid: bool}` |
| POST | `/v1/webhooks` | `url: str` | `200`, `{url: str}` |
| POST | `/v1/sandbox/ndr` | `reason_code: str`, `language: str`, `customer_name: str` — all optional (`{}` accepted) | `201`, `NdrItem` |

Notes on request types:
- `POST /v1/shipments/{awb}/address` documented `pincode` as `str`; an `int` pincode was also accepted in a probe and returned as `str` in the response. Prefer `str`.
- `GET /v1/pincodes/{pincode}` distinguishes `valid: bool` (well-formed 6-digit shape; observed `true` even for synthetic unserviceable pincodes) from `serviceable: bool` (present in the sandbox delivery area). `/address` enforces **serviceability**, not just format.
- `landmark` may be omitted; it then appears as `landmark: null` in `WriteResponse.address` and as `landmark: str` once supplied.
- `city` may be omitted on `/address`; the response then returns the shipment's existing city.
- `GET /v1/ndr?status=bogus` returned `200` with an empty `data` list (unrecognised status did not produce an error).

## Response schemas (field names and types)

### `NdrItem` (element of `GET /v1/ndr` `data`, and `POST /v1/sandbox/ndr` response)

```
{
  address: {city: str, line1: str, pincode: str},
  attempt_no: int,
  attempted_at: str,
  awb: str,
  brand: str,
  cod_amount: int,
  courier_remark: str,
  customer: {name: str, phone: str, preferred_language: str | null},
  items: list of {name: str, qty: int, sku: str},
  ndr_id: str,
  payment_mode: str,
  reason_code: str,
  status: str   // present only on the ?awb= single-shipment NDR query, not on paginated open/closed lists
}
```

`customer.preferred_language` is `null` for seeded NDRs without a language (consistent with the 613 noted in `docs/REQUIREMENTS.md`). `address` on an NDR item has no `landmark` field.

### `Shipment` (`GET /v1/shipments/{awb}`)

```
{
  address: {city: str, line1: str, pincode: str, landmark: str (optional, appears after /address write)},
  awb: str,
  brand: str,
  cod_amount: int,
  next_attempt: {date: str, slot: str} | null,
  opted_out: bool,
  payment_mode: str,
  status: str,
  timeline: list of {at: str, detail: str, event: str}
}
```

Before any write, `next_attempt` is `null` and `timeline` contained one item; after a reattempt write it contained two items and `next_attempt` became `{date: str, slot: str}`. `payment_link` was not present in this GET response.

### `WriteResponse` (all five `POST /v1/shipments/{awb}/*` writes)

```
{
  address: {city: str, landmark: str | null, line1: str, pincode: str},
  awb: str,
  next_attempt: {date: str, slot: str} | null,
  opted_out: bool,
  payment_link: str | null,
  payment_mode: str,
  status: str
}
```

`next_attempt` is `{date: str, slot: str}` after `/reattempt` and `null` otherwise; `payment_link` is `str` after `/payment-mode` and `null` otherwise.

### Other response objects

- `GET /v1/pincodes/{pincode}`: `{pincode: str, serviceable: bool, valid: bool}`
- `POST /v1/webhooks`: `{url: str}`
- `POST /v1/sandbox/tenants`: `{api_key: str, ndr_events: int, tenant_id: str}`
- Errors (all statuses): `{error: {code: str, message: str}}`

## Pagination

- `GET /v1/ndr` returns `{data, next_page, page, per_page, total}` with `page`, `per_page`, `total` as `int` and `next_page` as `int | null` (`null` at the end).
- With no `per_page` parameter, the observed page contained 50 items; `?per_page=50&page=1` and `page=2` each returned 50 items with `next_page` as `int`, confirming forward pagination. A page beyond the end (`page=9999`) returned `data: list[0]` and `next_page: null`, with `page`, `per_page`, `total` still `int`.
- `status=open` returns open NDRs; `status=closed` returned an empty list before writes and listed a test record after an `rto` write. Both list shapes omit `status` on `NdrItem`; `?awb=<awb>` returns a one-element `data` list whose item includes `status: str`.
- Non-integer `per_page` (e.g. `per_page=bogus`) returned `500` with the standard error object; `per_page` greater than 50, negative pages, and total page count were not probed.

## Errors

Every observed error body had the shape `{error: {code: str, message: str}}` (`Content-Type: application/json`). Only error strings that passed the safety check in "Method and safety notes" are recorded below.

| Status | Observed trigger | Verified `error.code` / `error.message` (where recorded) |
| --- | --- | --- |
| `401` | Missing bearer key on `/v1/*` | not recorded |
| `404` | Unknown AWB on `GET /v1/shipments/{awb}`; non-numeric pincode on `GET /v1/pincodes/{pincode}` | not recorded |
| `409` | Sunday re-attempt date; invalid `slot` value; missing `Idempotency-Key` header on a write | not recorded |
| `422` | Malformed re-attempt `date` string; re-attempt date more than 3 days ahead in IST; `/address` with a non-serviceable `pincode` or `line1` shorter than 5 characters | `NOT_SERVICEABLE` / `We do not deliver to this pincode`; `BAD_ADDRESS` / `line1 is required` |
| `429` | Documented only: rate limit exceeded (30 requests/minute per key), with `Retry-After` header — not triggered during probing | not observed |
| `500` | Non-integer `per_page` query parameter; docs also state the service is flaky and `5xx` should be retried | not recorded |

### Root cause of `/address` `422` on other pincodes

The earlier `422` responses were caused by **non-serviceable pincodes**, not by a mismatch with the shipment's original pincode or city. Earlier probes assumed a candidate pincode was serviceable because `/v1/pincodes/{pincode}` reported `valid: true`; in fact `valid` only checks the 6-digit format, while `serviceable` was `false` for those candidates. Confirmed on fresh sandbox NDRs:

- `GET /v1/pincodes/{pincode}` returned `valid: true, serviceable: false` for well-formed synthetic pincodes; posting any of them to `/address` returned `422 NOT_SERVICEABLE` (`We do not deliver to this pincode`).
- Using a **different** pincode that `/v1/pincodes/{pincode}` reported as serviceable succeeded (`200`) with the shipment's original city **and** with a different city. The rule does not depend on the original pincode, and `city` is not required to match either the original city or the pincode.
- `city` may be omitted; the response then carries the shipment's existing city.
- `line1` requires at least **5 characters as supplied**: lengths 4 or fewer (including whitespace-only) returned `422 BAD_ADDRESS` (`line1 is required`); 5 or more characters succeeded, including 5-letter strings with no digits and 4 letters plus padding spaces (so length is not trimmed before the minimum check). No house-number/digit requirement was observed.
- `landmark` remains optional; omitting it yields `landmark: null` in `WriteResponse.address`.

## Idempotency-Key behaviour

Writes accept an `Idempotency-Key` header (`str`); omitting it on `/reattempt` returned `409`.

**The key is tenant-global and is the sole cache lookup dimension.** Reusing a key returns the cached original response regardless of body, endpoint, or shipment:

- **Same key, same body** (tested on `/reattempt` and `/address`): `200`, response body identical to the first response, with header `idempotent-replay` added. No second write effect.
- **Same key, different body** (tested on `/reattempt` changing `slot` and `note`, and on `/address` changing `landmark`): `200`, response body **identical to the first response** (the new body is ignored), with header `idempotent-replay` added. No `409` or conflict error.
- **Same key on a different shipment** (`/address` and `/reattempt`): `200`, replays the original shipment's response, with `idempotent-replay` header.
- **Same key on a different endpoint** (e.g. key first used on `/address`, then reused on `/reattempt`): `200`, replays the original `/address` response, with `idempotent-replay` header.
- **Failed writes do not store the key**: after a `422` on `/address`, reusing that key on `/payment-mode` succeeded with a fresh response and no `idempotent-replay` header.
- `idempotent-replay` was absent on fresh writes and present on every cached replay.

**Implication for the application:** generate a unique `Idempotency-Key` per logical customer-confirmed operation (no key reuse across shipments, endpoints, or changed payloads), reuse the **same** key only for retries of that exact operation (including `429`/`5xx` retries), and derive keys without PII.

## Unverified / open items

- `error.code` / `error.message` strings for `401`, `404`, `409`, the re-attempt `422` variants, and `500` (not recorded; only the two `/address` errors were checked and recorded).
- `429` status, `Retry-After` value format, and `5xx` retry behaviour were not induced (staying under 30 requests/minute); documented from the docs page only.
- Whether `per_page` can exceed 50; behaviour of `page=0` or negative values.
- Whether `Idempotency-Key` entries expire; key cache lifetime and storage scope beyond the observed tenant-global replay.
- Whether `GET /v1/webhooks` exists (only `POST /v1/webhooks` is documented).
- `POST /v1/sandbox/ndr` accepted `{}`, but required/optional semantics of `reason_code`, `language`, `customer_name` were not probed field by field.
