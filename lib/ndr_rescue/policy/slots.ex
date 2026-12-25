defmodule NdrRescue.Policy.Slots do
  @moduledoc """
  Pure IST re-attempt slot window validation.

  Rules:
  - Window is today through +3 calendar days in IST (inclusive).
  - Sundays are never allowed for re-attempts.
  - Allowed windows: `:morning`, `:afternoon`, `:evening`.
  - Provisional same-day end cut-offs in IST (pending client confirmation, G2):
    morning ends 12:00, afternoon ends 17:00, evening ends 21:00.
  - `now` is always injected for determinism; UTC or offset `DateTime` values are
    converted to IST (fixed UTC+05:30, no DST).
  """

  @ist_offset_seconds 5 * 3600 + 30 * 60
  @max_days_ahead 3
  @valid_slots [:morning, :afternoon, :evening]

  @slot_end_times %{
    morning: ~T[12:00:00],
    afternoon: ~T[17:00:00],
    evening: ~T[21:00:00]
  }

  @type slot :: :morning | :afternoon | :evening
  @type now_input :: DateTime.t() | NaiveDateTime.t() | Date.t()
  @type error_reason :: :out_of_window | :sunday | :invalid_slot

  @doc """
  Returns the permitted slot atoms.
  """
  @spec slots() :: [slot()]
  def slots, do: @valid_slots

  @doc """
  Validates a requested `date_ist` and `slot` against an injected `now`.

  Returns `{:ok, {date_ist, normalized_slot}}` or
  `{:error, :out_of_window | :sunday | :invalid_slot}`.
  """
  @spec valid_slot?(Date.t() | String.t(), slot() | String.t(), now_input()) ::
          {:ok, {Date.t(), slot()}} | {:error, error_reason()}
  def valid_slot?(date_input, slot_input, now) do
    with {:ok, slot} <- parse_slot(slot_input),
         {:ok, date} <- parse_date(date_input),
         {:ok, {today_ist, now_time}} <- normalize_now(now),
         diff = Date.diff(date, today_ist),
         :ok <- check_date_range(diff),
         :ok <- check_not_sunday(date),
         :ok <- check_not_elapsed(diff, slot, now_time) do
      {:ok, {date, slot}}
    end
  end

  @doc """
  Converts an injected `DateTime` (UTC or offset) or `NaiveDateTime` (assumed IST)
  to a `NaiveDateTime` representing wall-clock time in IST.
  """
  @spec to_ist_naive(DateTime.t() | NaiveDateTime.t()) :: NaiveDateTime.t()
  def to_ist_naive(%DateTime{} = dt) do
    dt
    |> DateTime.to_unix(:second)
    |> Kernel.+(@ist_offset_seconds)
    |> DateTime.from_unix!(:second)
    |> DateTime.to_naive()
  end

  def to_ist_naive(%NaiveDateTime{} = ndt), do: ndt

  @doc """
  Returns the IST calendar date for an injected `now`.
  """
  @spec to_ist_date(now_input()) :: Date.t()
  def to_ist_date(%Date{} = date), do: date
  def to_ist_date(now), do: now |> to_ist_naive() |> NaiveDateTime.to_date()

  @doc """
  Lists all non-Sunday dates and non-elapsed slot windows in today..+3 IST.
  """
  @spec available_slots(now_input()) :: [%{date: Date.t(), slots: [slot()]}]
  def available_slots(now) do
    {:ok, {today_ist, _now_time}} = normalize_now(now)

    0..@max_days_ahead
    |> Enum.map(&Date.add(today_ist, &1))
    |> Enum.reject(&sunday?/1)
    |> Enum.map(fn date ->
      open_slots =
        Enum.filter(@valid_slots, fn slot ->
          match?({:ok, _}, valid_slot?(date, slot, now))
        end)

      %{date: date, slots: open_slots}
    end)
    |> Enum.reject(fn %{slots: open_slots} -> open_slots == [] end)
  end

  @doc """
  Returns `true` if the given IST date falls on a Sunday.
  """
  @spec sunday?(Date.t()) :: boolean()
  def sunday?(%Date{} = date), do: Date.day_of_week(date) == 7

  defp parse_slot(slot) when slot in @valid_slots, do: {:ok, slot}

  defp parse_slot(slot) when is_binary(slot) do
    case slot |> String.trim() |> String.downcase() do
      "morning" -> {:ok, :morning}
      "afternoon" -> {:ok, :afternoon}
      "evening" -> {:ok, :evening}
      _ -> {:error, :invalid_slot}
    end
  end

  defp parse_slot(_), do: {:error, :invalid_slot}

  defp parse_date(%Date{} = date), do: {:ok, date}

  defp parse_date(date_str) when is_binary(date_str) do
    case Date.from_iso8601(String.trim(date_str)) do
      {:ok, date} -> {:ok, date}
      {:error, _} -> {:error, :invalid_slot}
    end
  end

  defp parse_date(_), do: {:error, :invalid_slot}

  defp normalize_now(%Date{} = date), do: {:ok, {date, nil}}

  defp normalize_now(now) do
    ist = to_ist_naive(now)
    {:ok, {NaiveDateTime.to_date(ist), NaiveDateTime.to_time(ist)}}
  end

  defp check_date_range(diff) when diff >= 0 and diff <= @max_days_ahead, do: :ok
  defp check_date_range(_diff), do: {:error, :out_of_window}

  defp check_not_sunday(date) do
    if sunday?(date), do: {:error, :sunday}, else: :ok
  end

  defp check_not_elapsed(0, slot, %Time{} = now_time) do
    end_time = Map.fetch!(@slot_end_times, slot)

    if Time.compare(now_time, end_time) == :lt do
      :ok
    else
      {:error, :out_of_window}
    end
  end

  defp check_not_elapsed(_diff, _slot, _now_time), do: :ok
end
