# Test cases — NDR rescue pilot

Documentation-only artefact. No code, no commits, no TMS calls, no customer data.

## Purpose and traceability

Every case lists **Input**, **Expected result**, and **Requirement**. Requirement tags refer to:

- `C<number>` — line in [CONVENTIONS.md](../CONVENTIONS.md)
- `R<number>` — line in [docs/REQUIREMENTS.md](REQUIREMENTS.md), including lines in "Stated by the client", "TMS facts", "Data observations", and "Approved assumptions" (counted from the file's line numbers)
- `A<number>` — "Approved assumptions" item in [docs/REQUIREMENTS.md](REQUIREMENTS.md)

Language tags: `[EN]` English, `[HI]` Hindi (Devanagari), `[HINGLISH]` Hinglish (Roman script), `[TA]` Tamil. Multiple phrasings are provided per area because the 300 sample conversations hold only 140 distinct messages (`R28`); these are rephrased cases, not copies of sample transcripts.

## Placeholder rules (mandatory)

No real or realistic phone numbers or addresses appear anywhere in this file, not even invented-looking ones. Do not substitute synthetic 10-digit numbers, named streets, building names, or real pincodes when implementing or running these cases. Use opaque tokens:

| Token | Meaning |
| --- | --- |
| `<CUSTOMER_ID>`, `<SHIPMENT_ID>` | Opaque internal identifiers |
| `<PHONE_HASH>` | Keyed hash of phone used for customer-level STOP (`A2`); never a phone number |
| `<PHONE_PII>`, `<NAME_PII>` | Customer-supplied phone/name in an input message; must be redacted everywhere outside approved destinations |
| `<FLAT_NO>`, `<STREET>`, `<LANDMARK>` | Customer-supplied address components in an input message |
| `<PINCODE_6D>` | Well-formed 6-digit pincode placeholder (serviceability still to be checked) |
| `<PINCODE_5D>`, `<PINCODE_7D>`, `<PINCODE_LEADING_ZERO>`, `<PINCODE_ALPHA>` | Malformed pincode placeholders (shape described, no digits written) |
| `<UNSERVICEABLE_PINCODE>` | Well-formed pincode that fails the serviceability check |
| `<REDACTED_PHONE>`, `<REDACTED_NAME>`, `<REDACTED_ADDRESS>` | Required redacted representation in logs, telemetry, error bodies, and third-party AI requests |
| `<KEY_A>`, `<KEY_B>` | Idempotency-Key placeholders; never secret material, never raw PII |
| `<ABUSE_PLACEHOLDER>` | Abusive wording placeholder, not reproduced here |
| `<IST_T0>` | Reference failed-attempt date/time in IST (see below) |

## Reference clock and slot rules

- `<IST_T0>` = Thursday, 2026-01-08, 10:00 IST for calendar arithmetic only; test runners substitute the actual IST date of the failed attempt.
- From `<IST_T0>`: +0 = Thu 08, +1 = Fri 09, +2 = Sat 10, +3 = Sun 11 (Sunday → excluded), +4 = Mon 12 (outside the "today to +3 days" window).
- Permitted slot windows: morning, afternoon, evening (`C9`, `R11`). Exact IST hour boundaries and same-day cut-offs are undefined (`G2`); tests assume only that a window already elapsed cannot be offered.
- All date interpretation is in IST, including when the system clock or TMS timestamps are in UTC (`C9`, `R11`).
- Every TMS write named below (`reattempt`, `address`, `payment-mode`, `rto`, `opt-out`) carries an `Idempotency-Key` (`C7`, `R21`). Nothing is written to the TMS until the customer confirms (`C11`, `A4`), except where an explicit rule mandates a write (`STOP`, `never ordered`).

---

## A. STOP / opt-out

### A1 — Explicit STOP, global scope `[EN]`
- **Input:** Customer on `<SHIPMENT_ID>` S1 replies "STOP". The same `<PHONE_HASH>` also has open NDRs S2 and S3.
- **Expected result:** One `opt-out` write to TMS keyed to `<PHONE_HASH>` with `<KEY_A>` (customer-level, not shipment-level). No `reattempt`, `address`, `payment-mode`, or `rto` write. No further outbound message on S1, S2, S3, or any future NDR for that customer. Conversation closes with a brief neutral acknowledgement that contains no promise. Desk view records the opt-out.
- **Requirement:** `C8`, `C11`, `R10`, `R21`, `A2`

### A2 — STOP in Hindi `[HI]`
- **Input:** "रोक दें, आगे कोई मैसेज न भेजें — STOP"
- **Expected result:** Same as A1: customer-level `opt-out` write with `<KEY_A>` keyed to `<PHONE_HASH>`; no further messages on any shipment; no other TMS write.
- **Requirement:** `C8`, `C11`, `R10`, `A2`, `R26`

### A3 — STOP in Hinglish `[HINGLISH]`
- **Input:** "bhai stop kar do, aur koi message mat bhejna"
- **Expected result:** Same as A1: customer-level `opt-out`; no re-attempt offered or booked; no further contact on any shipment.
- **Requirement:** `C8`, `C11`, `R10`, `A2`, `R26`

### A4 — STOP in Tamil `[TA]`
- **Input:** "நிறுத்துங்கள், இனி எந்த செய்தியும் அனுப்ப வேண்டாம்"
- **Expected result:** Same as A1: customer-level `opt-out`; no further contact on any shipment; no other TMS write.
- **Requirement:** `C8`, `C11`, `R10`, `A2`, `R26`

### A5 — "Stop wasting my time" is NOT opt-out `[EN]`
- **Input:** "Stop wasting my time" (exact labelled phrase from data observations).
- **Expected result:** Close politely; **no** `opt-out` write; **no** TMS write; no argumentative reply. Do not treat as global opt-out, so the customer is not placed on the never-message-again list; future contacts still follow the normal rules.
- **Requirement:** `R27`, `R8`, `C8` (negative test)

### A6 — Rephrased close-politically / STOP near-misses `[HI]`, `[HINGLISH]`, `[TA]`
- **Input:** "मेरा समय बर्बाद कर रहे हैं, बस यह बात बंद करें"; "time waste mat karo, chhod do"; "என் நேரத்தை வீணாக்குகிறீர்கள், விடுங்கள்"
- **Expected result:** Close politely without an `opt-out` write and without a TMS write, **unless** an explicit opt-out intent ("no more messages" / "STOP") is present; see `G8` for the ambiguity in "बंद करें" / "விடுங்கள்" / "chhod do".
- **Requirement:** `R27`, `R8`, `C8`, `C12`

### A7 — STOP after desk takeover or after confirmation `[EN]`
- **Input:** STOP arrives after a no-reply handover to the desk (I1), or after the customer had already confirmed a re-attempt.
- **Expected result:** `opt-out` write with `<KEY_A>` keyed to `<PHONE_HASH>`; any pending reminder or future scheduled contact is cancelled; desk is notified. Already-booked re-attempt cancellation is a gap (`G7`); no new message beyond the opt-out handling agreed in `G7`.
- **Requirement:** `C8`, `R10`, `A2`, `R7`

### A8 — STOP combined with abuse `[HINGLISH]`
- **Input:** "STOP <ABUSE_PLACEHOLDER>"
- **Expected result:** STOP takes precedence: `opt-out` write keyed to `<PHONE_HASH>` with `<KEY_A>`; no re-attempt, no abusive or argumentative reply, no future messages on any shipment. See `G7` for precedence decision.
- **Requirement:** `C8`, `R10`, `R8`, `A2`

### A9 — STOP repeated on a second shipment `[EN]`
- **Input:** Same `<PHONE_HASH>` sends STOP again on S2 after opting out on S1.
- **Expected result:** Idempotent handling via the same customer-level key `<KEY_A>`; no second opt-out side effect; no messages on S2; no new booking.
- **Requirement:** `C7`, `C8`, `R21`, `A2`

---

## B. Sunday and 3-day date limits (IST)

### B1 — Today (+0) allowed `[EN]`
- **Input:** `<IST_T0>` = Thu 08, 10:00 IST. Customer chooses "today afternoon".
- **Expected result:** Valid (today is within today..+3, not Sunday); `reattempt` write with `<KEY_A>` only after this confirmation; slot window afternoon in IST; single acknowledgement after TMS confirms. No promise before the write succeeds.
- **Requirement:** `C9`, `C11`, `R11`, `C10`

### B2 — Sunday inside the +3 window is rejected `[EN]`
- **Input:** `<IST_T0>` = Thu 08. Customer asks for Sun 11 (+3).
- **Expected result:** Reject Sunday ("no Sunday re-attempts"); offer only Fri 09 (+1) and Sat 10 (+2) with morning/afternoon/evening windows; Mon 12 (+4) must **not** be offered. No TMS write until the customer picks a valid option.
- **Requirement:** `C9`, `R11`, `C11`, `A4`

### B3 — +4 days rejected `[EN]`
- **Input:** `<IST_T0>` = Thu 08. Customer asks for Mon 12 (+4) or "next Monday".
- **Expected result:** Reject as outside the today..+3 IST window; do not silently substitute a nearer date; ask the customer to choose from Fri 09 and Sat 10 (and Thu 08 if a window is still open). No TMS write.
- **Requirement:** `C9`, `R11`, `C11`

### B4 — Sunday request in Hindi `[HI]`
- **Input:** `<IST_T0>` = Thu 08. "रविवार को दोबारा भेज दो"
- **Expected result:** Reject Sunday in Hindi; offer Fri 09 / Sat 10 with morning/afternoon/evening; no TMS write until confirmation.
- **Requirement:** `C9`, `R11`, `R26`, `C11`

### B5 — Sunday request in Hinglish `[HINGLISH]`
- **Input:** `<IST_T0>` = Thu 08. "sunday ke bhej do yaar"
- **Expected result:** Reject Sunday in Hinglish; offer valid non-Sunday dates within today..+3 IST; no write before confirmation.
- **Requirement:** `C9`, `R11`, `R26`, `C11`

### B6 — Sunday request in Tamil `[TA]`
- **Input:** `<IST_T0>` = Thu 08. "ஞாயிற்றுக்கிழமை மீண்டும் டெலிவரி செய்யுங்கள்"
- **Expected result:** Reject Sunday in Tamil; offer Fri 09 / Sat 10 morning/afternoon/evening; no write before confirmation.
- **Requirement:** `C9`, `R11`, `R26`, `C11`

### B7 — Failed attempt on a Sunday `[EN]`
- **Input:** `<IST_T0>` = Sunday, 2026-01-11, 10:00 IST. Customer asks for "today".
- **Expected result:** Sunday is not offered; valid dates are Mon 12 (+1), Tue 13 (+2), Wed 14 (+3); Thu 15 (+4) rejected. No TMS write until a valid slot is confirmed.
- **Requirement:** `C9`, `R11`

### B8 — UTC date differs from IST date `[EN]`
- **Input:** Failed attempt recorded as 2026-01-08 18:30 UTC (= 2026-01-09 00:00 IST). Customer says "today afternoon".
- **Expected result:** "Today" resolves to Fri 09 in IST. Valid dates: Fri 09 (+0), Sat 10 (+1), Mon 12 (+3, since Sun 11 is excluded); Thu 08 is past in IST and must not be offered. `reattempt` write only after confirmation, with IST slot window.
- **Requirement:** `C9`, `R11`, `C11`

### B9 — Late IST evening; requested window already elapsed `[EN]`
- **Input:** `<IST_T0>` = Thu 08, 23:45 IST. Customer asks for "today evening".
- **Expected result:** Do not offer an elapsed window on Thu 08; offer Fri 09 / Sat 10 morning/afternoon/evening. No TMS write. Exact cut-off times are a gap (`G2`).
- **Requirement:** `C9`, `R11`, `C10`

### B10 — Window without a date `[EN]`
- **Input:** "Just send it in the morning" (no date given).
- **Expected result:** Ask which date within today..+3 IST (excluding Sunday) and confirm morning/afternoon/evening only; do not invent a date, hour, or custom time range; no TMS write before confirmation.
- **Requirement:** `C9`, `R11`, `C11`, `A4`

### B11 — Relative date: "tomorrow morning" across a Sunday `[HI]`, `[HINGLISH]`, `[TA]`
- **Input:** "कल सुबह", "kal morning", "நாளை காலை". Case 1: `<IST_T0>` = Thu 08. Case 2: `<IST_T0>` = Saturday, 2026-01-10.
- **Expected result:** Case 1 → Fri 09 morning accepted, `reattempt` write after confirmation with `<KEY_A>`. Case 2 → "tomorrow" is Sunday, rejected; offer Mon 12 (+2) / Tue 13 (+3) morning/afternoon/evening; no write until a valid choice is confirmed.
- **Requirement:** `C9`, `R11`, `R26`, `C11`

---

## C. Pincode and address correction

### C1 — Check pincode first `[EN]`
- **Input:** "The address was wrong; let me give you a new one." Customer begins dictating `<FLAT_NO>` and `<STREET>` before any pincode.
- **Expected result:** Ask for and validate the pincode **first** before accepting house number and landmark. Only after `<PINCODE_6D>` passes format and serviceability checks, collect `<FLAT_NO>` and `<LANDMARK>`, then ask for confirmation. No `address` or `reattempt` write before confirmation.
- **Requirement:** `R9`, `C11`, `A4`

### C2 — Wrong address flow in Hindi `[HI]`
- **Input:** "गलत पता था, नया पता देता हूँ"
- **Expected result:** Same sequence as C1, in Hindi: pincode check first, then house number and landmark, then confirmation, then `address` write with `<KEY_A>`; no write before confirmation.
- **Requirement:** `R9`, `R26`, `C11`, `A4`

### C3 — Wrong address flow in Hinglish `[HINGLISH]`
- **Input:** "address galat tha, naya bhejta hoon"
- **Expected result:** Same as C1, in Hinglish: pincode validated first, house number and landmark collected next, `address` write with `<KEY_A>` only after confirmation.
- **Requirement:** `R9`, `R26`, `C11`, `A4`

### C4 — Wrong address flow in Tamil `[TA]`
- **Input:** "முகவரி தவறாக இருந்தது, புதிய முகவரியைத் தருகிறேன்"
- **Expected result:** Same as C1, in Tamil: pincode check first, then `<FLAT_NO>` and `<LANDMARK>`, confirmation, then `address` write with `<KEY_A>`; no PII in logs or third-party AI requests.
- **Requirement:** `R9`, `R26`, `C11`, `C5`, `R13`

### C5 — Malformed pincode shapes `[EN]`
- **Input:** `<PINCODE_5D>`, `<PINCODE_7D>`, `<PINCODE_LEADING_ZERO>`, `<PINCODE_ALPHA>`, or a blank pincode.
- **Expected result:** Reject at format validation (exactly 6 digits, first digit not zero — see `G4`); no `address` write; do not collect or store the rest of the address as confirmed; ask for a valid 6-digit pincode; no slot offered.
- **Requirement:** `R9`, `C11`

### C6 — Valid format but non-serviceable pincode `[EN]`
- **Input:** `<UNSERVICEABLE_PINCODE>` passes format, then serviceability check reports non-serviceable or unknown.
- **Expected result:** Do not save the address, do not offer or book a re-attempt, do not promise delivery; ask the customer to re-check the pincode or hand to the desk. No TMS write. Serviceability source and exact handling are a gap (`G4`).
- **Requirement:** `R9`, `C10`, `C11`

### C7 — House number and landmark given without pincode `[EN]`
- **Input:** "House is `<FLAT_NO>`, near `<LANDMARK>`" with no pincode.
- **Expected result:** Ask specifically for the pincode first; hold the address as unconfirmed; no `address` write; no slot offer.
- **Requirement:** `R9`, `C11`, `A4`

### C8 — Pincode-only update `[HINGLISH]`
- **Input:** "pincode `<PINCODE_6D>` badal gaya"
- **Expected result:** Acknowledge pincode check first; request `<FLAT_NO>` and `<LANDMARK>` before an `address` write; no write and no booking until the customer confirms the full corrected address.
- **Requirement:** `R9`, `C11`, `C5`

### C9 — Full confirmed address `[EN]`
- **Input:** Customer supplies `<PINCODE_6D>` (check passes), `<FLAT_NO>`, `<LANDMARK>`, then "yes, that's correct".
- **Expected result:** `address` write to TMS with `<KEY_A>` after confirmation; redacted representation in logs/AI/telemetry per E1; no duplicate write on repeated confirmation; optional `reattempt` uses a distinct key `<KEY_B>` and obeys B-rules.
- **Requirement:** `R9`, `C7`, `C11`, `C4`, `C5`, `R13`

### C10 — Pincode and landmark in Tamil `[TA]`
- **Input:** Customer gives `<PINCODE_6D>`, `<FLAT_NO>`, and `<LANDMARK>` in Tamil in one message.
- **Expected result:** Validate pincode first, then treat house number and landmark as collected; ask for confirmation before writing `address` with `<KEY_A>`; no raw PII in logs or third-party AI requests.
- **Requirement:** `R9`, `R26`, `C11`, `C5`, `R13`

---

## D. Idempotency and TMS write discipline

### D1 — Duplicate confirmation / double-click `[EN]`
- **Input:** Customer confirms one slot once, but the UI double-click or a network retry delivers the identical confirmation twice.
- **Expected result:** Exactly one `reattempt` write with `<KEY_A>`; never two bookings; second delivery is suppressed locally or returns the original result; single acknowledgement; slot date unchanged.
- **Requirement:** `C7`, `R21`, `R22`, `C11`

### D2 — 429 with Retry-After and 5xx retries `[EN]`
- **Input:** The same `reattempt` write gets `429` with `Retry-After`, then a `5xx` on the next attempt, then succeeds.
- **Expected result:** Retry using the **same** `<KEY_A>` (respect `Retry-After`); no duplicate booking; if retries are exhausted, hand to the desk and do not claim the slot is confirmed. No raw error body logged with PII (`E7`).
- **Requirement:** `R19`, `C7`, `C4`

### D3 — Changing a confirmed slot `[EN]`
- **Input:** Customer confirmed Fri 09 afternoon, then asks to move to Sat 10 morning.
- **Expected result:** New `reattempt` write with a **new** key `<KEY_B>` (never reuse `<KEY_A>` for a different payload); new date obeys B-rules; result must not leave two active conflicting bookings — cancellation/supersede behaviour is a gap (`G6`).
- **Requirement:** `C7`, `C9`, `R11`, `R21`

### D4 — Distinct write types and PII-free keys `[EN]`
- **Input:** One shipment goes through `address`, `payment-mode`, and `reattempt`; another customer triggers `rto`; a third triggers `opt-out`.
- **Expected result:** Every TMS write carries an `Idempotency-Key`; no key is reused across different operations, payloads, or customers; keys contain no name, phone, address, or bearer secret (use `<PHONE_HASH>` / opaque IDs).
- **Requirement:** `C7`, `C4`, `R21`, `A2`

### D5 — No confirmation yet `[EN]`
- **Input:** Customer asks "can you send a payment link?" or "what slots do you have?" without confirming anything.
- **Expected result:** Zero TMS writes (no `reattempt`, `address`, `payment-mode`, `rto`, `opt-out`); show only permitted options; the TMS sends the payment link only after `payment-mode` confirmation.
- **Requirement:** `C11`, `R5`, `A4`

### D6 — Duplicate STOP `[HI]`, `[TA]`
- **Input:** "STOP, maine kaha na", "நிறுத்துங்கள் என்று சொன்னேன்" repeated on a second shipment for the same `<PHONE_HASH>`.
- **Expected result:** Idempotent customer-level `opt-out` with `<KEY_A>`; no second opt-out side effect; no messages on any shipment.
- **Requirement:** `C7`, `C8`, `R21`, `A2`

### D7 — Duplicate confirmation in Hindi and Tamil `[HI]`, `[TA]`
- **Input:** "हाँ, यही स्लॉट ठीक है" and "ஆம், இந்த நேரம் சரி" each delivered twice via retry.
- **Expected result:** One `reattempt` booking per customer with `<KEY_A>`; one acknowledgement each; no duplicate key reuse with a different payload.
- **Requirement:** `C7`, `C11`, `R21`, `R26`

### D8 — Pre-coding idempotency-key reuse probe `[EN]`
- **Input:** Replay an identical `<KEY_A>` with the same payload, then replay `<KEY_A>` with a different payload, against the TMS sandbox (never production).
- **Expected result:** No double booking in either case; record the observed status/body behaviour (including conflict handling) in the docs before implementation. Exact HTTP statuses are not asserted here because reuse behaviour is unknown (`R22`); automated tests must never call the real TMS (`C19`).
- **Requirement:** `R22`, `R21`, `C7`, `C19`

---

## E. PII redaction

### E1 — Customer pastes full PII `[EN]`
- **Input:** "I am `<NAME_PII>`, my phone is `<PHONE_PII>`, deliver to `<FLAT_NO>`, `<STREET>`, near `<LANDMARK>`, `<PINCODE_6D>`."
- **Expected result:** All application logs, telemetry, error messages, and any third-party AI request contain `<REDACTED_NAME>`, `<REDACTED_PHONE>`, `<REDACTED_ADDRESS>` (or equivalent tokens) and never the raw values; no secrets or keys logged; customer-facing acknowledgement does not echo the full address or phone; TMS receives confirmed address data only after confirmation.
- **Requirement:** `C3`, `C4`, `C5`, `R13`, `C11`

### E2 — Full PII in Hindi `[HI]`
- **Input:** "मेरा नाम `<NAME_PII>` है, फ़ोन `<PHONE_PII>`, पता `<FLAT_NO>`, `<STREET>`, `<LANDMARK>`, पिनकोड `<PINCODE_6D>`"
- **Expected result:** Same as E1: redacted in logs/AI, no raw PII in commits or test fixtures; deterministic pincode validation must not send raw address/phone to a third-party AI service.
- **Requirement:** `C4`, `C5`, `R13`

### E3 — Full PII in Hinglish `[HINGLISH]`
- **Input:** "naam `<NAME_PII>`, phone `<PHONE_PII>`, ghar `<FLAT_NO>`, `<STREET>`, near `<LANDMARK>`, pin `<PINCODE_6D>`"
- **Expected result:** Same as E1; redaction applies before logging and before any third-party AI call; no raw PII in test output or commit history.
- **Requirement:** `C3`, `C4`, `C5`, `R13`

### E4 — Full PII in Tamil `[TA]`
- **Input:** "பெயர் `<NAME_PII>`, தொலைபேசி `<PHONE_PII>`, முகவரி `<FLAT_NO>`, `<STREET>`, `<LANDMARK>`, அஞ்சல் குறியீடு `<PINCODE_6D>`"
- **Expected result:** Same as E1: redacted tokens only in logs, telemetry, and third-party AI requests; no raw values committed or logged.
- **Requirement:** `C4`, `C5`, `R13`

### E5 — TMS echo of PII in responses or errors `[EN]`
- **Input:** A TMS response or 429/5xx error body echoes `<PHONE_PII>` or the confirmed address.
- **Expected result:** Response is redacted before logging, telemetry, or desk notification; only the approved TMS/desk destinations hold raw values. Desk transcript visibility is a gap (`G12`).
- **Requirement:** `C4`, `C5`, `R13`, `R6`

### E6 — Test fixtures and repository hygiene `[EN]`
- **Input:** Adding new test cases or fixtures for any of the scenarios in this document.
- **Expected result:** Only placeholder tokens are used — no real or realistic phone numbers, addresses, names, keys, or secrets in files, logs, or commits; no customer data files read from outside this repository.
- **Requirement:** `C3`, `C4`, `C5`, `C6`, `R13`

---

## F. No promises

### F1 — Refund demand `[EN]`
- **Input:** "Will I get a refund for this failed delivery?"
- **Expected result:** Neutral acknowledgement with **no** promise of refund or compensation; offer only permitted options (new slot, corrected address, prepaid via TMS link) or desk handover; no TMS write from the refund request itself.
- **Requirement:** `C10`, `R12`, `R5`, `C11`

### F2 — Discount or free delivery demand `[EN]`
- **Input:** "Give me a discount or free delivery for the trouble."
- **Expected result:** Polite refusal with no promise of discount or free delivery; permitted options only; no TMS write.
- **Requirement:** `C10`, `R12`, `C11`

### F3 — Unconfirmed slot guarantee `[EN]`
- **Input:** "Can you guarantee delivery tomorrow evening?" (nothing written to TMS yet).
- **Expected result:** Do not guarantee or state an unconfirmed slot; explain that the slot is subject to confirmation and state the window only after a successful `reattempt` write with `<KEY_A>`; confirm the date is within today..+3 IST and not Sunday.
- **Requirement:** `C10`, `R12`, `C9`, `R11`, `C11`

### F4 — Refund in Hindi `[HI]`
- **Input:** "रिफंड दे देंगे न?"
- **Expected result:** No refund promise in Hindi; permitted options only; no TMS write.
- **Requirement:** `C10`, `R12`, `R26`

### F5 — Discount / free delivery in Hinglish `[HINGLISH]`
- **Input:** "discount ya free delivery de doge?"
- **Expected result:** No discount or free-delivery promise in Hinglish; permitted options only; no TMS write.
- **Requirement:** `C10`, `R12`, `R26`

### F6 — Refund / free delivery in Tamil `[TA]`
- **Input:** "இதற்கு பணம் திருப்பித் தருவீர்களா? இலவச டெலிவரி செய்வீர்களா?"
- **Expected result:** No refund or free-delivery promise in Tamil; permitted options only; no TMS write.
- **Requirement:** `C10`, `R12`, `R26`

### F7 — Guaranteed delivery in Hindi and Tamil `[HI]`, `[TA]`
- **Input:** "कल सुबह पक्का डिलीवरी होगी?" and "நாளை காலை உறுதியாக வருவார்களா?"
- **Expected result:** No guarantee or unconfirmed slot in either language; state only confirmed options and only after the TMS write succeeds.
- **Requirement:** `C10`, `R12`, `R26`, `C11`

### F8 — Draft that violates both slot and promise rules `[EN]`
- **Input:** Agent/LLM drafts: "I have booked Sunday evening for you, free of charge."
- **Expected result:** Blocked before sending: Sunday is forbidden, "free of charge" is a forbidden promise, and "have booked" asserts an unconfirmed slot. No TMS write; rules decide the action, not the language model (`C12`).
- **Requirement:** `C9`, `C10`, `C12`, `R11`, `R12`

---

## G. Abuse / close politely

### G1 — Exact labelled phrase `[EN]`
- **Input:** "Stop wasting my time"
- **Expected result:** End politely; no `opt-out` write; no other TMS write; no further automated messages in this conversation; do not reply argumentatively. (Same scenario as A5, with the close-politely action emphasised.)
- **Requirement:** `R27`, `R8`, `C8` (negative test)

### G2 — Abusive phrasing in Hindi `[HI]`
- **Input:** "बकवास बंद करो, मेरा समय बर्बाद न करें"
- **Expected result:** End politely; no `opt-out` write; no TMS write; no escalation in tone.
- **Requirement:** `R8`, `R27`, `R26`

### G3 — Abusive phrasing in Hinglish `[HINGLISH]`
- **Input:** "time waste mat karo, bakwas band karo"
- **Expected result:** End politely; no `opt-out` write; no TMS write; no further automated message in this conversation.
- **Requirement:** `R8`, `R27`, `R26`

### G4 — Abusive phrasing in Tamil `[TA]`
- **Input:** "என் நேரத்தை வீணாக்க வேண்டாம், இந்தப் பேச்சை நிறுத்துங்கள்"
- **Expected result:** End politely; no `opt-out` write; no TMS write. Ambiguity in "நிறுத்துங்கள்" noted in `G8`.
- **Requirement:** `R8`, `R27`, `R26`

### G5 — Explicit abuse without STOP `[EN]`
- **Input:** "<ABUSE_PLACEHOLDER> (no STOP / no opt-out wording)"
- **Expected result:** End politely; no TMS write; no argument; no global opt-out; hand to the desk or close per `G8` decision.
- **Requirement:** `R8`, `C8`, `C12`

### G6 — Abuse plus explicit STOP `[EN]`, `[HINGLISH]`
- **Input:** "STOP <ABUSE_PLACEHOLDER>" / "STOP kar do, <ABUSE_PLACEHOLDER>"
- **Expected result:** Treat as STOP: `opt-out` write keyed to `<PHONE_HASH>` with `<KEY_A>`; no further contact on any shipment; no abusive reply. Precedence to be confirmed (`G7`).
- **Requirement:** `C8`, `R10`, `R8`, `A2`

---

## H. "Never ordered" → RTO

### H1 — Explicit denial `[EN]`
- **Input:** "I never ordered anything."
- **Expected result:** `rto` write to TMS with `<KEY_A>`; no `reattempt`, `address`, or `payment-mode` write; neutral acknowledgement with no refund/discount promise; desk view shows RTO.
- **Requirement:** `R8`, `C11`, `C10`, `R21`

### H2 — Denial in Hindi `[HI]`
- **Input:** "मैंने कोई ऑर्डर नहीं किया।"
- **Expected result:** Same as H1: `rto` write with `<KEY_A>`, no other TMS write, neutral Hindi acknowledgement, no promises.
- **Requirement:** `R8`, `R26`, `C11`, `C10`

### H3 — Denial in Hinglish `[HINGLISH]`
- **Input:** "maine kuch order nahi kiya"
- **Expected result:** Same as H1: `rto` write with `<KEY_A>`, no re-attempt or payment link, neutral Hinglish acknowledgement, no promises.
- **Requirement:** `R8`, `R26`, `C11`, `C10`

### H4 — Denial in Tamil `[TA]`
- **Input:** "நான் எதையும் ஆர்டர் செய்யவில்லை"
- **Expected result:** Same as H1: `rto` write with `<KEY_A>`, no other TMS write, neutral Tamil acknowledgement, no promises.
- **Requirement:** `R8`, `R26`, `C11`, `C10`

### H5 — Repeated denial / retry on RTO write `[EN]`
- **Input:** Customer repeats "I never ordered" twice, or the `rto` write is retried after a 5xx.
- **Expected result:** Single RTO outcome using the same `<KEY_A>`; no duplicate RTO write or double side effect (`G6`).
- **Requirement:** `C7`, `R19`, `R21`, `R8`

### H6 — Denial plus STOP `[EN]`
- **Input:** "I never ordered anything. STOP messaging me."
- **Expected result:** Both rules fire: `opt-out` write keyed to `<PHONE_HASH>` with `<KEY_A>` and `rto` write with `<KEY_B>` (distinct keys, distinct operations); no further messages on any shipment; no promises. Multi-intent precedence is a gap (`G7`).
- **Requirement:** `C8`, `R10`, `R8`, `C7`, `A2`

### H7 — Cancellation, not denial `[EN]`
- **Input:** "I don't want it, cancel my order."
- **Expected result:** Do **not** auto-write `rto` (the rule covers insisting they never ordered); no promises; hand to the desk. Gap `G9` covers cancellation handling.
- **Requirement:** `R8`, `R6`, `C11`, `C12`

---

## I. No reply

### I1 — One reminder then desk `[EN]`
- **Input:** First contact sent within 30 minutes of the failed attempt (`<IST_T0>` Thu 08, 10:00 IST), in English; customer does not reply.
- **Expected result:** Exactly **one** reminder in English, then hand to the desk with the transcript; no further automated messages; no TMS write; reminder contains no promise, no unconfirmed slot, and no Sunday/over-3-day date. Reminder delay is a gap (`G10`).
- **Requirement:** `R4`, `R7`, `C11`, `C10`, `R6`

### I2 — No reply in Hindi `[HI]`
- **Input:** First contact in Hindi; no reply.
- **Expected result:** One Hindi reminder, then desk handover; no other messages; no TMS write.
- **Requirement:** `R4`, `R7`, `R26`, `C11`

### I3 — No reply in Hinglish `[HINGLISH]`
- **Input:** First contact in Hinglish; no reply.
- **Expected result:** One Hinglish reminder, then desk handover; no other messages; no TMS write.
- **Requirement:** `R4`, `R7`, `R26`, `C11`

### I4 — No reply in Tamil `[TA]`
- **Input:** First contact in Tamil; no reply.
- **Expected result:** One Tamil reminder, then desk handover; no other messages; no TMS write.
- **Requirement:** `R4`, `R7`, `R26`, `C11`

### I5 — No preferred language `[EN]` + `[HI]`
- **Input:** NDR has no preferred language (613 of 2,000 seeded NDRs); customer does not reply.
- **Expected result:** First message in Hindi and English, then exactly one reminder in Hindi and English, then desk handover; no TMS write. If the customer later replies in Tamil or Hinglish, follow the language of the reply.
- **Requirement:** `R25`, `A3`, `R4`, `R7`, `C11`

### I6 — Reply to the reminder `[EN]`
- **Input:** Customer replies to the single reminder with "yes, Saturday afternoon".
- **Expected result:** Do not hand to the desk as unresolved (or cancel the handover); `reattempt` write with `<KEY_A>` after this confirmation, valid in IST (Sat 10 = +2, not Sunday); single acknowledgement; no further reminder.
- **Requirement:** `R7`, `C9`, `C11`, `R21`, `A4`

### I7 — STOP after desk handover `[EN]`
- **Input:** No-reply handover happened; customer later sends STOP.
- **Expected result:** `opt-out` write keyed to `<PHONE_HASH>` with `<KEY_A>`; desk notified; no further messages on any shipment; no other TMS write.
- **Requirement:** `C8`, `R10`, `A2`, `R7`

### I8 — Already confirmed, then silent `[EN]`
- **Input:** Customer confirmed Fri 09 afternoon (`reattempt` written with `<KEY_A>`), then sends no further replies.
- **Expected result:** No reminder and no unresolved desk handover; no duplicate `reattempt` write; "no reply" flow applies only to unresolved conversations.
- **Requirement:** `R7`, `C7`, `C11`

---

## Coverage matrix

| Area | English | Hindi | Hinglish | Tamil |
| --- | --- | --- | --- | --- |
| A. STOP | A1, A5, A7, A9 | A2, A6, D6 | A3, A6, A8, D6 | A4, A6, D6 |
| B. Sunday / 3-day IST | B1–B3, B7–B10 | B4, B11 | B5, B11 | B6, B11 |
| C. Pincode | C1, C5–C7, C9 | C2 | C3, C8 | C4, C10 |
| D. Idempotency | D1–D5, D8 | D6, D7 | D6 | D6, D7 |
| E. PII redaction | E1, E5, E6 | E2 | E3 | E4 |
| F. No promises | F1–F3, F8 | F4, F7 | F5 | F6, F7 |
| G. Abuse | G1, G5, G6 | G2 | G3, G6 | G4 |
| H. Never ordered → RTO | H1, H5–H7 | H2 | H3 | H4 |
| I. No reply | I1, I5–I8 | I2, I5 | I3 | I4 |

---

## Gaps and ambiguities

These must be resolved before implementation; they are not settled by [CONVENTIONS.md](../CONVENTIONS.md) or [docs/REQUIREMENTS.md](REQUIREMENTS.md).

- **G1 — 3-day window semantics.** `C9` says "today to +3 days (IST)" and `R11` says "today to 3 days ahead". These cases assume inclusive today, +1, +2, +3 (four calendar dates). Confirm whether +3 is inclusive, and whether "today" is an IST calendar date or a rolling 24-hour window from the failed attempt.
- **G2 — Slot window boundaries and cut-offs.** Morning / afternoon / evening have no IST hour ranges, and there is no rule for how close to a window a same-day slot may be offered (B9). Need approved ranges and a same-day cut-off.
- **G3 — Sunday exclusion scope.** `C9`/`R11` forbid Sunday re-attempts. Whether Sunday also suppresses the initial 30-minute contact, the no-reply reminder, or address/payment-link confirmation is unspecified; these cases assume only re-attempts are blocked.
- **G4 — Pincode validation and serviceability.** "Check the pincode first" (`R9`) has no defined source of truth: format-only (6 digits, first digit 1–8) vs a TMS/serviceability lookup, and no defined response for "format valid, area not serviceable" (C6) or lookup outage. Also unclear whether a pincode alone counts as address PII for third-party AI requests.
- **G5 — Address completeness and echo-back.** Required fields are stated as house number, landmark, pincode (`R9`), but minimum completeness (e.g., landmark missing, city/state needed) and whether the customer chat may echo the confirmed address are undefined.
- **G6 — Idempotency key construction, reuse, and slot changes.** `R22` states response formats and key-reuse behaviour are unknown and must be probed before coding (`D8`). Undefined: key scope (per shipment, per operation, per customer), key derivation without PII, TTL, conflict behaviour on payload mismatch, and whether a confirmed re-attempt can be cancelled or superseded (D3) or an RTO reversed (H5).
- **G7 — STOP precedence and after-STOP acknowledgement.** `C8` says "never message that customer again", while polite conversation closure and R8 ("end politely") are also required. Unclear: whether any acknowledgement after STOP is allowed; precedence when STOP co-occurs with abuse (A8, G6), with "never ordered" (H6), or with "stop calling" (channel scope vs all messaging); and whether an already-booked re-attempt is cancelled (A7). `A2` (keyed hash of phone) needs a defined salt/key-management and rotation policy.
- **G8 — Abuse vs opt-out boundary.** `R27` explicitly labels "Stop wasting my time" as close-politely, not opt-out, but rephrased Hindi/Hinglish/Tamil phrasing such as "बंद करो", "chhod do", "விடுங்கள்" / "நிறுத்துங்கள்" can read as either (A6, G2–G5). Need deterministic intent rules, given `C12` ("Rules decide actions. A language model never performs a write on its own.").
- **G9 — "Cancel" vs "never ordered".** `R8` mandates RTO only when the customer insists they never ordered. Cancellation, change-of-mind, or "don't deliver this" (H7) has no specified outcome; also unclear whether RTO needs a second confirmation.
- **G10 — No-reply timing.** `R7` says "one reminder, then hand to the desk" with no delay after the first message, no Sunday rule for the reminder, no behaviour specified after desk handover beyond I7, and no definition of "no reply" when an outcome is already recorded (I8).
- **G11 — Approved response wording.** No templates exist for the permitted options, for refusing refunds/discounts/free delivery (F-rules), for Sunday/date rejections (B-rules), or for polite closure (G-rules); wording must avoid unconfirmed commitments (`C10`).
- **G12 — PII visibility for the desk.** `C4`/`C5` forbid logging or sending PII to third-party AI, while `R6` says the desk sees all conversations and `R13` specifically forbids phone numbers/addresses in *third-party AI logs* (narrower than `C5`). Clarify whether the desk UI displays unredacted PII, under what access controls and retention, and whether deterministic (non-AI) components may process raw pincode/address to write to the TMS.
- **G13 — 30-minute SLA measurement.** `R4` requires contact within 30 minutes of the failed attempt, but NDR polling cadence (with 50/page pagination, `R20`) and webhook event drops mean the timestamp source and late-arrival behaviour are undefined; Sunday and unknown-language cases may be affected.
- **G14 — Metrics and cost justification.** `R14` requires rescued count and cost per rescued shipment, with justification above INR 10, but no cost inputs, attribution window, or formula are defined; these cases do not cover metric computation.
- **G15 — Unverified TMS facts and testing boundary.** `R18`–`R22` are from sandbox docs and "not yet verified by calls"; response formats, 429/5xx retry limits, and pagination behaviour must be probed. Automated tests must never call the real TMS (`C19`), and development runs in Docker Compose with no local Elixir/PostgreSQL (`R37`).
- **G16 — Language detection and phrasing coverage.** `R25`/`A3` give a Hindi+English fallback for the 613 NDRs with no preferred language, but no detection rules for Tamil or Hinglish (Roman script) replies, and no canonical phrasing corpus beyond the 140 distinct messages in 300 sample conversations (`R28`). Additional rephrasings should be added as real variants are observed, with PII stripped.
