defmodule NdrRescue.Policy do
  @moduledoc """
  Pure, deterministic policy facade for `ndr_rescue`.

  No database, network, LLM, or Logger side effects live in this module or its
  submodules.
  """

  alias NdrRescue.Policy.{Guardrails, Intent, Pincode, Slots}

  @doc """
  Validates a re-attempt slot against the IST today..+3 window (no Sundays,
  slots `:morning`, `:afternoon`, `:evening`). Always inject `now`.
  """
  defdelegate valid_slot?(date_ist, slot, now), to: Slots

  @doc """
  Lists available non-Sunday dates and non-elapsed slot windows in IST.
  """
  defdelegate available_slots(now), to: Slots

  @doc """
  Classifies a customer message into a deterministic intent across EN, HI,
  Hinglish, and TA. Returns `{:ok, :unclear}` when ambiguous.
  """
  @spec classify_message(String.t() | nil, atom() | String.t() | nil, atom() | nil) ::
          {:ok, Intent.intent()}
  def classify_message(text, lang \\ nil, state \\ nil),
    do: Intent.classify_message(text, lang, state)

  @doc """
  Validates pincode format and required address fields (`house`, `landmark`,
  `pincode`, and `line1` >= 5 characters).
  """
  defdelegate validate_address_fields(params), to: Pincode

  @doc """
  Checks pincode format (6 ASCII digits, first digit 1-8).
  """
  defdelegate valid_pincode?(pincode), to: Pincode, as: :valid_format?

  @doc """
  Validates pincode format before calling an injected serviceability checker.
  """
  defdelegate check_pincode(pincode, checker_fun), to: Pincode, as: :check

  @doc """
  Authorizes a TMS write against STOP, desk ownership, and confirmation rules.
  """
  defdelegate authorize_write(conversation, action), to: Guardrails

  @doc """
  Blocks outbound replies that promise refunds, discounts, free delivery,
  guarantees, or unconfirmed slots.
  """
  @spec guard_reply(String.t() | nil, keyword()) :: :ok | {:error, :forbidden_promise}
  def guard_reply(text, opts \\ []), do: Guardrails.guard_reply(text, opts)

  @doc """
  Selects the opening message language (`:bilingual` = Hindi + English when missing).
  """
  @spec opening_lang(atom() | String.t() | nil) :: :en | :hi | :hinglish | :ta | :bilingual
  def opening_lang(lang) when lang in [:en, :hi, :hinglish, :ta], do: lang

  def opening_lang(lang) when is_binary(lang) do
    case lang |> String.trim() |> String.downcase() do
      "en" -> :en
      "english" -> :en
      "hi" -> :hi
      "hindi" -> :hi
      "hinglish" -> :hinglish
      "ta" -> :ta
      "tamil" -> :ta
      _ -> :bilingual
    end
  end

  def opening_lang(_), do: :bilingual
end
