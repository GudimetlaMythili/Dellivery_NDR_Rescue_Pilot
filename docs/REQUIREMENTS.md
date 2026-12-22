# Requirements and decisions

## Stated by the client
- Contact every NDR customer within 30 minutes of the failed attempt, on chat, in their language.
- Offer a new slot, a corrected address, or prepaid instead of cash (TMS sends the payment link).
- Write outcomes to the TMS. The desk sees all conversations and can take over.
- No reply: one reminder, then hand to the desk.
- Abusive customer: end politely. Insists they never ordered: mark return-to-origin (RTO).
- Wrong address: collect house number, landmark and pincode; check the pincode first.
- STOP: call opt-out and never message again.
- Re-attempts: today to 3 days ahead, no Sundays; morning, afternoon, evening.
- No promises of refunds, discounts or free delivery.
- No customer phone numbers or addresses in third-party AI logs.
- Show rescued count and cost per rescued shipment (above INR 10 needs justification).
- Targets (4 weeks): pilot RTO from 31% to below 24%; re-attempt success above 70%;
  median resolution under 2 hours.

## TMS facts (from the sandbox docs page, not yet verified by calls)
- Bearer key; 30 requests/minute per key; 429 with Retry-After; 5xx should be retried.
- NDR list is paginated (50 per page). Webhooks exist but drop events, so poll.
- Writes: reattempt, address, payment-mode, rto, opt-out. All accept Idempotency-Key.
- Response formats and idempotency-key reuse behaviour are unknown: probe before coding.

## Data observations
- 2,000 seeded NDRs, all COD; 613 have no preferred language.
- Languages in samples: English, Hindi, Hinglish (Roman script), Tamil.
- "Stop wasting my time" is labelled close-politely, not opt-out.
- 300 sample conversations hold only 140 distinct messages: add rephrased test cases.

## Approved assumptions
1. Chat is a simulated web chat.
2. STOP applies to the customer across all shipments (keyed hash of phone).
3. No preferred language: first message in Hindi and English, then follow replies.
4. Nothing is written to the TMS until the customer confirms.

## Stack
- Development runs in Docker Compose; no local Elixir or PostgreSQL.
- Elixir and Phoenix (LiveView): preferred, being adopted.
- Database: PostgreSQL recommended, pending approval.

## Open questions
- Actual deadline.
- Do competition rules allow a public repository and AI coding tools?
- Will a hosted language model be used at all?