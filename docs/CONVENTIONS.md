# Conventions (apply to people and AI tools)

## Safety rules
- Never commit or log secrets, customer names, phone numbers or addresses.
- Never send phone numbers or addresses to a third-party AI service.
- Never read customer data files outside this repository.
- Every TMS write carries an Idempotency-Key. Never double-book a re-attempt.
- STOP: opt out and never message that customer again.
- Re-attempts: today to +3 days (IST), never Sunday; morning, afternoon or evening.
- Never promise refunds, discounts, free delivery or unconfirmed slots.
- Write to the TMS only after the customer confirms.
- Rules decide actions. A language model never performs a write on its own.

## Working rules
- One task per branch. Edit only the files the task lists.
- Read existing code before changing it.
- Shared files have one owner at a time: mix.exs, mix.lock, config/, router,
  priv/repo/migrations/, CONVENTIONS.md, docs/.
- New functionality needs tests. Tests never call the real TMS.
- Do not commit or push unless the task says so.
- Report: files changed, decisions and why, test output, uncertainties.