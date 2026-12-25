defmodule NdrRescue.Pii do
  @moduledoc """
  Pure PII helpers for phone hashing and redaction before logging or sending text
  to any external AI service.

  No database, network, or Logger calls are made here.
  """

  @redacted_phone "<REDACTED_PHONE>"
  @redacted_address "<REDACTED_ADDRESS>"
  @redacted_name "<REDACTED_NAME>"
  @redacted_secret "<REDACTED_SECRET>"

  # Matches +91 / 0 / plain 10-digit Indian mobile numbers and general +CC 10-13 digit phones.
  # Does not match 6-digit pincodes.
  @phone_regex ~r/(?<!\d)(?:\+?\d{1,3}[\s.-]?)?(?:\(\d{2,4}\)[\s.-]?)?(?:\d[\s.-]?){9}\d(?!\d)/

  # Matches standalone 6-digit Indian pincodes (first digit 1-8).
  @pincode_regex ~r/(?<!\d)[1-8]\d{5}(?!\d)/

  # Labelled name patterns (EN / HI / Hinglish / TA).
  @name_label_regex ~r/\b(?:my\s+name\s+is|name\s*[:=-]|naam\s*[:=-]?)\s+[^\n,.;|]+/iu
  @name_unicode_regex ~r/(?:मेरा\s+नाम|பெயர்)\s*[:=-]?\s*[^\n,.;|]+?(?=\s+(?:है|हैं)(?:\s|$|[,.;|])|[,.;|\n]|$)/u

  # Labelled address spans (EN / HI / Hinglish / TA).
  # Stops at newline or semicolon or an explicit phone/name label marker.
  @address_label_regex ~r/(?:\b(?:address|addr|deliver\s+to|delivery\s+at|flat(?:\s*no\.?)?|house(?:\s*no\.?)?|h\.?\s*no\.?|door(?:\s*no\.?)?|plot(?:\s*no\.?)?|apt\.?|apartment|landmark|near|pincode|pin\s*code|pin|ghar(?:\s+ka\s+pata)?)\s*[:=-]?\s*[^\n;|]+|(?<![\p{L}\p{M}])(?:पता|पिनकोड|पिन\s*कोड|घर|फ़्लैट|फ्लैट|முகவரி|அஞ்சல்\s*குறியீடு)\s*[:=-]?\s*[^\n;|]+)/iu

  @phone_keys MapSet.new([
                "phone",
                "phone_number",
                "mobile",
                "mobile_number",
                "msisdn",
                "contact_phone",
                "tel"
              ])

  @address_keys MapSet.new([
                  "address",
                  "addr",
                  "line1",
                  "line2",
                  "street",
                  "house",
                  "house_number",
                  "flat",
                  "landmark",
                  "pincode",
                  "pin",
                  "pin_code",
                  "postal_code"
                ])

  @name_keys MapSet.new(["name", "customer_name", "full_name", "recipient_name"])

  @secret_keys MapSet.new([
                 "authorization",
                 "api_key",
                 "apikey",
                 "token",
                 "access_token",
                 "bearer",
                 "secret",
                 "password",
                 "pepper"
               ])

  @doc """
  Computes a keyed HMAC-SHA256 hex digest for a normalized phone number.

  Used to enforce global STOP opt-outs across shipments without storing raw phones
  outside the restricted contact table.
  """
  @spec hash_phone(String.t(), String.t()) ::
          {:ok, String.t()} | {:error, :invalid_phone | :invalid_pepper}
  def hash_phone(phone, pepper) when is_binary(phone) and is_binary(pepper) do
    cond do
      String.trim(pepper) == "" ->
        {:error, :invalid_pepper}

      true ->
        case normalize_phone(phone) do
          {:ok, normalized} ->
            digest =
              :crypto.mac(:hmac, :sha256, pepper, normalized)
              |> Base.encode16(case: :lower)

            {:ok, digest}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  def hash_phone(_phone, pepper) when not is_binary(pepper), do: {:error, :invalid_pepper}
  def hash_phone(_phone, _pepper), do: {:error, :invalid_phone}

  @doc """
  Normalizes a phone string to digits only (stripping Indian country code `91` when
  12 digits or trunk `0` when 11 digits).
  """
  @spec normalize_phone(String.t()) :: {:ok, String.t()} | {:error, :invalid_phone}
  def normalize_phone(phone) when is_binary(phone) do
    digits = String.replace(phone, ~r/\D/, "")

    normalized =
      cond do
        String.length(digits) == 12 and String.starts_with?(digits, "91") ->
          String.slice(digits, 2, 10)

        String.length(digits) == 11 and String.starts_with?(digits, "0") ->
          String.slice(digits, 1, 10)

        true ->
          digits
      end

    if String.length(normalized) in 10..15 do
      {:ok, normalized}
    else
      {:error, :invalid_phone}
    end
  end

  def normalize_phone(_), do: {:error, :invalid_phone}

  @doc """
  Redacts customer names, phone numbers, and addresses from free-form text.

  Replaces detected values with `<REDACTED_NAME>`, `<REDACTED_PHONE>`, and
  `<REDACTED_ADDRESS>`.
  """
  @spec redact(String.t() | nil) :: String.t()
  def redact(nil), do: ""

  def redact(text) when is_binary(text) do
    text
    |> redact_names()
    |> redact_phones()
    |> redact_addresses()
    |> redact_pincodes()
  end

  @doc """
  Recursively redacts sensitive keys and free-form string values inside maps and lists.
  """
  @spec redact_map(term()) :: term()
  def redact_map(map) when is_map(map) and not is_struct(map) do
    Map.new(map, fn {key, value} ->
      {key, redact_key_value(key, value)}
    end)
  end

  def redact_map(list) when is_list(list), do: Enum.map(list, &redact_map/1)
  def redact_map(value) when is_binary(value), do: redact(value)
  def redact_map(value), do: value

  @doc """
  Returns `true` if the text contains no obvious unredacted phone numbers or
  6-digit pincode patterns.
  """
  @spec safe_for_ai?(String.t() | nil) :: boolean()
  def safe_for_ai?(nil), do: true

  def safe_for_ai?(text) when is_binary(text) do
    not Regex.match?(@phone_regex, text) and not Regex.match?(@pincode_regex, text)
  end

  defp redact_names(text) do
    text
    |> replace_labelled(@name_label_regex, @redacted_name)
    |> replace_unicode_name(@name_unicode_regex)
  end

  defp replace_unicode_name(text, regex) do
    Regex.replace(regex, text, fn match ->
      cond do
        String.starts_with?(match, "मेरा") -> "मेरा नाम #{@redacted_name}"
        String.starts_with?(match, "பெயர்") -> "பெயர் #{@redacted_name}"
        true -> @redacted_name
      end
    end)
  end

  defp redact_phones(text) do
    Regex.replace(@phone_regex, text, fn match ->
      digit_count = match |> String.replace(~r/\D/, "") |> String.length()

      if digit_count >= 10 do
        @redacted_phone
      else
        match
      end
    end)
  end

  defp redact_addresses(text) do
    Regex.replace(@address_label_regex, text, fn match ->
      case Regex.run(
             ~r/^(\s*(?:address|addr|deliver\s+to|delivery\s+at|flat(?:\s*no\.?)?|house(?:\s*no\.?)?|h\.?\s*no\.?|door(?:\s*no\.?)?|plot(?:\s*no\.?)?|apt\.?|apartment|landmark|near|pincode|pin\s*code|pin|ghar(?:\s+ka\s+pata)?|पता|पिनकोड|पिन\s*कोड|घर|फ़्लैट|फ्लैट|முகவரி|அஞ்சல்\s*குறியீடு)\s*[:=-]?\s*)/iu,
             match
           ) do
        [_, prefix] -> prefix <> @redacted_address
        _ -> @redacted_address
      end
    end)
  end

  defp redact_pincodes(text) do
    Regex.replace(@pincode_regex, text, @redacted_address)
  end

  defp replace_labelled(text, regex, replacement) do
    Regex.replace(regex, text, fn match ->
      case Regex.run(
             ~r/^(\s*(?:my\s+name\s+is|name\s*[:=-]|naam\s*[:=-]?)\s+)/iu,
             match
           ) do
        [_, prefix] -> prefix <> replacement
        _ -> replacement
      end
    end)
  end

  defp redact_key_value(key, value) do
    normalized_key = key |> to_string() |> String.downcase()

    cond do
      MapSet.member?(@secret_keys, normalized_key) -> @redacted_secret
      MapSet.member?(@phone_keys, normalized_key) -> @redacted_phone
      MapSet.member?(@address_keys, normalized_key) -> @redacted_address
      MapSet.member?(@name_keys, normalized_key) -> @redacted_name
      true -> redact_map(value)
    end
  end
end
