defmodule NdrRescue.Policy.Intent do
  @moduledoc """
  Deterministic intent classification for customer messages.

  Rules decide actions; this module performs no writes and calls no LLM.
  """

  @type intent ::
          :stop
          | :close_polite
          | :confirm
          | :reject
          | :propose_slot
          | :propose_address
          | :propose_prepaid
          | :never_ordered
          | :unclear

  @spec classify_message(String.t() | nil, String.t() | atom() | nil, term()) ::
          {:ok, intent()}
  def classify_message(text, _lang \\ nil, _state \\ nil)

  def classify_message(text, _lang, _state) when is_binary(text) do
    normalized =
      text
      |> String.downcase()
      |> String.replace(~r/[[:punct:]]+/u, " ")
      |> String.replace(~r/\s+/u, " ")
      |> String.trim()

    cond do
      normalized == "" ->
        {:ok, :unclear}

      time_waste_or_abuse?(normalized) ->
        {:ok, :close_polite}

      opt_out?(normalized) ->
        {:ok, :stop}

      true ->
        {:ok, :unclear}
    end
  end

  def classify_message(_text, _lang, _state), do: {:ok, :unclear}

  defp opt_out?(normalized) do
    explicit_opt_out_phrase?(normalized) or stop_opt_out?(normalized)
  end

  defp explicit_opt_out_phrase?(normalized) do
    Enum.any?(
      [
        "unsubscribe",
        "message mat bhejo",
        "msg mat bhejo",
        "aur koi message mat bhejna",
        "koi message mat bhejna",
        "no more messages",
        "do not message",
        "don't message",
        "dont message"
      ],
      &contains_phrase?(normalized, &1)
    )
  end

  # "stop" is treated as opt-out unless the message is clearly time-waste/abuse.
  # The time-waste/abuse case is handled before this function is called.
  defp stop_opt_out?(normalized) do
    contains_word?(normalized, "stop")
  end

  defp time_waste_or_abuse?(normalized) do
    Enum.any?(
      [
        "wasting my time",
        "waste my time",
        "time waste",
        "timewaste"
      ],
      &contains_phrase?(normalized, &1)
    )
  end

  defp contains_phrase?(normalized, phrase) do
    String.contains?(normalized, phrase)
  end

  defp contains_word?(normalized, word) do
    Regex.match?(~r/(?:^|\s)#{Regex.escape(word)}(?:\s|$)/u, normalized)
  end
end
