defmodule NdrRescue.Conversations.Parser do
  @moduledoc """
  Deterministic extraction of slot proposals and address fields from customer
  text across English, Hindi (Devanagari), Hinglish and Tamil.

  Rules live here that `NdrRescue.Policy.Intent` deliberately leaves out:
  day-offset and slot-word parsing (including clock times like `11am`), address
  component splitting, and promise-request detection for the no-promise path.
  `NdrRescue.Policy.Slots` remains the authority for window/Sunday validation.
  """

  alias NdrRescue.Policy

  @pincode_regex ~r/(?<!\d)[1-8]\d{5}(?!\d)/

  @promise_regex ~r/\b(?:refund|discount|free\s+delivery|free\s+shipping|money\s+back|guarantee(?:d)?|compensation|cashback|coupon)\b|(?:रिफंड|छूट|मुफ्त\s+डिलीवरी|पक्का\s+डिलीवरी|डिस्काउंट|पैसे\s+वापस)|(?:பணம்\s+திருப்பி|தள்ளுபடி|இலவச\s+டெலிவரி)/iu

  @slot_words %{
    morning: ["morning", "subah", "सुबह", "காலை"],
    afternoon: ["afternoon", "dopahar", "दोपहर", "மதியம்"],
    evening: ["evening", "shaam", "शाम", "மாலை"]
  }

  @weekday_names %{
    "monday" => 1,
    "mon" => 1,
    "tuesday" => 2,
    "tue" => 2,
    "wednesday" => 3,
    "wed" => 3,
    "thursday" => 4,
    "thu" => 4,
    "friday" => 5,
    "fri" => 5,
    "saturday" => 6,
    "sat" => 6,
    "sunday" => 7,
    "sun" => 7,
    "someday" => :skip,
    "ravivar" => 7
  }

  @doc "True when the text asks for refunds/discounts/free delivery/guarantees."
  @spec promise_request?(String.t()) :: boolean()
  def promise_request?(text) when is_binary(text), do: Regex.match?(@promise_regex, text)
  def promise_request?(_), do: false

  @doc """
  True when a turn reads as an off-topic or informational question rather than
  a proposal; the engine answers such turns with a redirect, never a guessed
  slot or address.
  """
  @spec question?(String.t() | nil) :: boolean()
  def question?(nil), do: false

  def question?(text) when is_binary(text) do
    Regex.match?(
      ~r/\?|\b(?:what|why|when|who|where|how|kya|kyu|kab|kaun|kahan)\b|(?:क्या|क्यों|कब|कौन|कहाँ|என்ன|ஏன்|எப்போது|யார்|எங்கே)/iu,
      text
    )
  end

  @doc """
  Parses a slot proposal into `%{day_offset: integer, slot: atom}`.

  Returns `{:error, :missing_date}`, `{:error, :missing_slot}`,
  `{:error, :out_of_window}` or `{:error, :sunday}`; date resolution and window
  validation are delegated to `Policy.Slots` against the injected `now`.
  """
  @spec parse_slot_proposal(String.t(), DateTime.t() | NaiveDateTime.t() | Date.t()) ::
          {:ok, %{day_offset: integer(), slot: atom()}} | {:error, atom()}
  def parse_slot_proposal(text, now) when is_binary(text) do
    with :ok <- has_text(text),
         {:ok, offset} <- day_offset(text, now),
         {:ok, slot} <- slot(text) do
      base_date = Policy.Slots.to_ist_date(now)
      date = Date.add(base_date, offset)

      case Policy.valid_slot?(date, slot, now) do
        {:ok, {^date, ^slot}} -> {:ok, %{day_offset: offset, slot: slot}}
        {:error, reason} -> {:error, reason}
        _ -> {:error, :out_of_window}
      end
    end
  end

  def parse_slot_proposal(_, _), do: {:error, :missing_date}

  @doc """
  Parses address components from text: `pincode`, `line1`, optional `landmark`.

  Pincode-first rule: a malformed or missing pincode returns
  `{:error, :missing_pincode | :invalid_pincode}` and the caller must ask for
  the pincode before any address write. `line1` falls back to `previous_line1`
  so a later turn supplying only a pincode keeps earlier house details.
  """
  @spec parse_address(String.t(), keyword()) ::
          {:ok, %{line1: String.t(), landmark: String.t() | nil, pincode: String.t()}}
          | {:error, :missing_pincode | :invalid_pincode | :missing_line1}
  def parse_address(text, opts \\ [])

  def parse_address(text, opts) when is_binary(text) do
    pincode = extract_pincode(text) || loose_pincode(text)

    with {:ok, pincode} <- validate_pincode(pincode),
         {:ok, line1, landmark} <- split_line1_landmark(text, pincode, opts) do
      {:ok, %{line1: line1, landmark: landmark, pincode: pincode}}
    end
  end

  def parse_address(_, _), do: {:error, :missing_pincode}

  @doc "Extracts the first well-formed standalone 6-digit pincode, or nil."
  @spec extract_pincode(String.t()) :: String.t() | nil
  def extract_pincode(text) when is_binary(text) do
    case Regex.run(@pincode_regex, text) do
      [pin | _] -> pin
      _ -> nil
    end
  end

  def extract_pincode(_), do: nil

  # Detects any standalone 6-digit run so malformed shapes (leading zero,
  # alpha-adjacent junk) surface as :invalid_pincode instead of missing.
  defp loose_pincode(text) when is_binary(text) do
    case Regex.run(~r/(?<!\d)\d{6}(?!\d)/, text) do
      [pin | _] -> pin
      _ -> nil
    end
  end

  defp loose_pincode(_), do: nil

  defp has_text(text) do
    if String.trim(text) == "", do: {:error, :missing_date}, else: :ok
  end

  defp day_offset(text, now) do
    down = String.downcase(text)

    day_after? =
      Regex.match?(~r/\bday[\s-]+after\b|parso|परसो|மறுநாள்/iu, text) or
        String.contains?(down, "day-after")

    tomorrow? =
      Enum.any?(["tomorrow", "kal", "कल", "நாளை"], fn word ->
        String.contains?(text, word) or String.contains?(down, word)
      end)

    today? =
      Enum.any?(["today", "aaj", "आज", "இன்று"], fn word ->
        String.contains?(text, word) or String.contains?(down, word)
      end)

    cond do
      day_after? -> {:ok, 2}
      tomorrow? -> {:ok, 1}
      today? -> {:ok, 0}
      true -> weekday_offset(down, now)
    end
  end

  defp weekday_offset(down, now) do
    base_dow = now |> Policy.Slots.to_ist_date() |> Date.day_of_week()

    found =
      Enum.find_value(@weekday_names, fn {name, dow} ->
        dow != :skip && String.contains?(down, name) && dow
      end)

    case found do
      nil ->
        {:error, :missing_date}

      7 ->
        {:error, :sunday}

      dow ->
        forward = rem(dow - base_dow + 7, 7)
        offset = if forward == 0, do: 7, else: forward

        if offset > 3, do: {:error, :out_of_window}, else: {:ok, offset}
    end
  end

  defp slot(text) do
    down = String.downcase(text)

    found =
      Enum.find_value(@slot_words, fn {slot, words} ->
        Enum.any?(words, fn word ->
          String.contains?(text, word) or String.contains?(down, word)
        end) && slot
      end)

    case found do
      nil -> clock_time_slot(down)
      slot -> {:ok, slot}
    end
  end

  defp clock_time_slot(down) do
    case Regex.run(~r/(\d{1,2})\s*(am|pm)/, down) do
      [_, hour_s, meridiem] ->
        hour = String.to_integer(hour_s)
        hour = if meridiem == "pm" and hour < 12, do: hour + 12, else: hour

        cond do
          hour in 9..11 -> {:ok, :morning}
          hour in 12..16 -> {:ok, :afternoon}
          hour in 17..20 -> {:ok, :evening}
          true -> {:error, :missing_slot}
        end

      _ ->
        {:error, :missing_slot}
    end
  end

  defp validate_pincode(nil), do: {:error, :missing_pincode}

  defp validate_pincode(pincode) do
    if Policy.valid_pincode?(pincode), do: {:ok, pincode}, else: {:error, :invalid_pincode}
  end

  defp split_line1_landmark(text, pincode, opts) do
    previous_line1 = Keyword.get(opts, :previous_line1, "")
    previous_landmark = Keyword.get(opts, :previous_landmark)

    without_pin =
      text
      |> String.replace(pincode, " ")
      |> String.replace(~r/\b(?:pincode|pin\s*code|pin)\b[:,\s]*/iu, " ")
      |> String.replace(~r/(?:पिनकोड|पिन\s*कोड|அஞ்சல்\s*குறியீடு)\s*[:,]?/u, " ")
      |> String.trim()

    {head, landmark_from_text} = split_landmark(without_pin)

    line1 =
      head
      |> String.replace(~r/^\s*(?:my\s+)?(?:new\s+|corrected\s+)?address(?:\s+is)?[:,\s-]*/iu, "")
      |> String.replace(~r/^\s*(?:गलत|नया)\s*पता\s*[:,-]?\s*/u, "")
      |> String.replace(~r/^\s*(?:புதிய|தவறான)\s*முகவரி\s*[:,-]?\s*/u, "")
      |> String.replace(~r/\b(?:address|पता|मुகவரி)\b/u, " ")
      |> String.replace(~r/\s+/, " ")
      |> String.trim()

    landmark =
      case landmark_from_text do
        nil -> previous_landmark
        value -> value |> String.replace(~r/\s+/, " ") |> String.trim()
      end

    line1 =
      cond do
        line1 == "" or String.length(line1) < 5 ->
          previous_line1 |> String.replace(~r/\s+/, " ") |> String.trim()

        true ->
          line1
      end

    if line1 == "" or String.length(line1) < 5 do
      {:error, :missing_line1}
    else
      {:ok, line1, landmark}
    end
  end

  defp split_landmark(text) do
    case Regex.split(~r/\s*(?:landmark|near)\s*[:,-]?\s*/iu, text, parts: 2) do
      [head] -> {head, nil}
      [head, tail] -> {head, tail}
      other -> {Enum.join(other, " "), nil}
    end
  end
end
