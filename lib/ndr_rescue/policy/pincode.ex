defmodule NdrRescue.Policy.Pincode do
  @moduledoc """
  Pure Indian pincode format validation and address field checks.

  Enforces checking the pincode first (6 ASCII digits, first digit 1-8 per gap G4),
  plus house number, landmark, and `line1` (minimum 5 characters).
  """

  @pincode_regex ~r/\A[1-8][0-9]{5}\z/
  @min_line1_length 5

  @type field_error ::
          :missing_pincode
          | :invalid_pincode
          | :missing_house
          | :missing_landmark
          | :missing_line1
          | :line1_too_short

  @doc """
  Returns `true` if `pincode` is exactly 6 ASCII digits with first digit in 1..8.
  """
  @spec valid_format?(term()) :: boolean()
  def valid_format?(pincode) when is_binary(pincode) do
    pincode
    |> String.trim()
    |> then(&Regex.match?(@pincode_regex, &1))
  end

  def valid_format?(_), do: false

  @doc """
  Validates pincode format and returns the trimmed 6-digit string.
  """
  @spec validate(term()) :: {:ok, String.t()} | {:error, :missing_pincode | :invalid_pincode}
  def validate(pincode) when is_binary(pincode) do
    trimmed = String.trim(pincode)

    cond do
      trimmed == "" -> {:error, :missing_pincode}
      Regex.match?(@pincode_regex, trimmed) -> {:ok, trimmed}
      true -> {:error, :invalid_pincode}
    end
  end

  def validate(nil), do: {:error, :missing_pincode}
  def validate(_), do: {:error, :invalid_pincode}

  @doc """
  Checks pincode format before calling an injected pure `checker_fun`.

  Never invokes `checker_fun` on malformed pincodes.
  """
  @spec check(term(), (String.t() -> {:ok, :serviceable | :unserviceable} | {:error, term()})) ::
          {:ok, :serviceable | :unserviceable} | {:error, term()}
  def check(pincode, checker_fun) when is_function(checker_fun, 1) do
    with {:ok, normalized} <- validate(pincode) do
      checker_fun.(normalized)
    end
  end

  @doc """
  Validates required address fields for a corrected-address write.

  Validates `pincode` first, then `house` (also accepts `house_number`), `landmark`,
  and `line1` (must be at least 5 characters after trimming). Accepts atom or string
  keys without converting strings to atoms.
  """
  @spec validate_address_fields(map()) ::
          {:ok, %{house: String.t(), landmark: String.t(), pincode: String.t(), line1: String.t()}}
          | {:error, [field_error()]}
  def validate_address_fields(params) when is_map(params) do
    pincode_raw = get_field(params, [:pincode, "pincode"])
    house = normalize_text(get_field(params, [:house, "house", :house_number, "house_number"]))
    landmark = normalize_text(get_field(params, [:landmark, "landmark"]))
    line1 = normalize_text(get_field(params, [:line1, "line1"]))

    pincode_errors =
      case validate(pincode_raw) do
        {:ok, _} -> []
        {:error, reason} -> [reason]
      end

    house_errors = if house == "", do: [:missing_house], else: []
    landmark_errors = if landmark == "", do: [:missing_landmark], else: []

    line1_errors =
      cond do
        line1 == "" -> [:missing_line1]
        String.length(line1) < @min_line1_length -> [:line1_too_short]
        true -> []
      end

    errors = pincode_errors ++ house_errors ++ landmark_errors ++ line1_errors

    if errors == [] do
      {:ok, pincode} = validate(pincode_raw)
      {:ok, %{house: house, landmark: landmark, pincode: pincode, line1: line1}}
    else
      {:error, errors}
    end
  end

  def validate_address_fields(_),
    do: {:error, [:missing_pincode, :missing_house, :missing_landmark, :missing_line1]}

  defp get_field(map, keys) do
    Enum.find_value(keys, fn key ->
      case Map.fetch(map, key) do
        {:ok, value} when not is_nil(value) -> value
        _ -> nil
      end
    end)
  end

  defp normalize_text(value) when is_binary(value), do: String.trim(value)
  defp normalize_text(_), do: ""
end
