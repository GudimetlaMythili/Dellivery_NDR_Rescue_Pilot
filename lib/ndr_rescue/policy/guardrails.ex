defmodule NdrRescue.Policy.Guardrails do
  @moduledoc """
  Pure write authorization gate and outbound reply promise guard.
  """

  @allowed_actions [:reattempt, :address, :payment_mode, :rto, :opt_out]
  @terminal_states [:resolved, :closed_polite]

  @promise_patterns [
    # Refunds / reimbursement
    ~r/\b(?:refund(?:ed|ing|s)?|money\s+back|reimburse(?:d|ment)?)\b/iu,
    ~r/(?:रिफंड|पैसे\s+वापस|पैसा\s+वापस)/u,
    ~r/\b(?:paise?\s+wapas|paisa\s+wapas)\b/iu,
    ~r/(?:பணம்\s+திருப்பி|ரீஃ?பண்ட்)/u,
    # Discounts / vouchers / cashback
    ~r/\b(?:discount(?:ed|s)?|coupon(?:s)?|voucher(?:s)?|cashback|compensat(?:e|ion))\b/iu,
    ~r/(?:डिस्काउंट|छूट|कूपन|कैशबैक|मुआवजा)/u,
    ~r/\b(?:chhoot)\b/iu,
    ~r/(?:தள்ளுபடி|கூப்பன்|கேஷ்பேக்)/u,
    # Free delivery / waived charges
    ~r/\b(?:free\s+delivery|free\s+shipping|free\s+of\s+charge|no\s+delivery\s+charge|waive(?:d)?(?:\s+the)?\s+fee)\b/iu,
    ~r/(?:मुफ्त\s+डिलीवरी|फ्री\s+डिलीवरी|निःशुल्क\s+डिलीवरी)/u,
    ~r/\b(?:muft\s+delivery)\b/iu,
    ~r/(?:இலவச\s+டெலிவரி|இலவசம்)/u,
    # Guarantees / promises
    ~r/\b(?:guarantee(?:d|s)?|promise(?:d|s)?|100%\s*sure|definitely\s+(?:deliver|be\s+delivered))\b/iu,
    ~r/(?:पक्का\s+डिलीवरी|गारंटी)/u,
    ~r/\b(?:pakka\s+delivery)\b/iu,
    ~r/(?:உறுதியாக\s+வருவ|உத்தரவாதம்)/u
  ]

  @booking_claim_patterns [
    ~r/\b(?:(?:i(?:'ve|\s+have)|we(?:'ve|\s+have))\s+(?:already\s+)?booked|has\s+been\s+(?:booked|confirmed)|(?:slot|re-?attempt|delivery)\s+is\s+(?:already\s+)?(?:booked|confirmed)|is\s+(?:already\s+)?(?:booked|confirmed)\s+for)\b/iu,
    ~r/(?:बुक\s+कर\s+दिया|कन्फर्म\s+हो\s+गया)/u,
    ~r/\b(?:book\s+kar\s+diya|confirm\s+ho\s+gaya)\b/iu,
    ~r/(?:புக்\s+ஆகிவிட்டது|உறுதி\s+செய்யப்பட்டது)/u
  ]

  @filler_negation_regex ~r/\bno\s+(?:problem|worries|worry|doubt|issues?|hesitation|question)\b/iu
  @negation_regex ~r/\b(?:cannot|can'?t|won'?t|will\s+not|do\s+not|don'?t|not|no|never|unable\s+to|nahi|nahin)\b|(?:नहीं|मत|முடியாது|இல்லை)/iu

  @type write_action :: :reattempt | :address | :payment_mode | :rto | :opt_out
  @type auth_error :: :not_confirmed | :opted_out | :desk_owned | :invalid_action

  @doc """
  Checks whether a TMS write is permitted for the given `conversation` state.

  - `:opt_out` is always allowed (STOP takes immediate effect and is idempotent).
  - All other writes are blocked if the customer is opted out, if the conversation
    is desk-owned/escalated, if the conversation is already closed/resolved, or if
    `confirmed?: true` has not been set.
  """
  @spec authorize_write(map(), write_action()) :: :ok | {:error, auth_error()}
  def authorize_write(conversation, action) when is_map(conversation) do
    state = Map.get(conversation, :state)
    owner = Map.get(conversation, :owner)
    opted_out? = Map.get(conversation, :opted_out?, false) or state == :opted_out
    confirmed? = Map.get(conversation, :confirmed?, false)

    cond do
      action not in @allowed_actions ->
        {:error, :invalid_action}

      action == :opt_out ->
        :ok

      opted_out? ->
        {:error, :opted_out}

      state in @terminal_states ->
        {:error, :invalid_action}

      owner == :desk or state == :escalated ->
        {:error, :desk_owned}

      confirmed? != true ->
        {:error, :not_confirmed}

      true ->
        :ok
    end
  end

  def authorize_write(_conversation, _action), do: {:error, :invalid_action}

  @doc """
  Guards an outbound reply draft against forbidden promises (refunds, discounts,
  free delivery, guarantees, or unconfirmed slot booking claims).

  Pass `confirmed?: true` only after a TMS write has succeeded.
  """
  @spec guard_reply(String.t() | nil, keyword()) :: :ok | {:error, :forbidden_promise}
  def guard_reply(text, opts \\ [])

  def guard_reply(nil, _opts), do: :ok

  def guard_reply(text, opts) when is_binary(text) do
    confirmed? = Keyword.get(opts, :confirmed?, false)

    patterns =
      if confirmed? do
        @promise_patterns
      else
        @promise_patterns ++ @booking_claim_patterns
      end

    violation? =
      text
      |> split_clauses()
      |> Enum.any?(fn clause ->
        clause_has_affirmative_match?(clause, patterns)
      end)

    if violation? do
      {:error, :forbidden_promise}
    else
      :ok
    end
  end

  def guard_reply(_text, _opts), do: {:error, :forbidden_promise}

  defp split_clauses(text) do
    Regex.split(~r/[.!?;,]+|\b(?:but|however)\b/iu, text, trim: true)
  end

  defp clause_has_affirmative_match?(clause, patterns) do
    negation_text = Regex.replace(@filler_negation_regex, clause, "")

    Enum.any?(patterns, fn pattern ->
      Regex.match?(pattern, clause) and not Regex.match?(@negation_regex, negation_text)
    end)
  end
end
