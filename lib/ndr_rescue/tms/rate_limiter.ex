defmodule NdrRescue.Tms.RateLimiter do
  @moduledoc """
  Shared sliding-window limiter for all TMS HTTP traffic, retries included.

  `rate` is `{limit, window_ms}`: no more than `limit` attempts inside ANY
  rolling `window_ms` interval. The limiter keeps a log of the monotonic
  timestamps of the last granted attempts; an attempt is granted only while
  fewer than `limit` logged timestamps are younger than `window_ms`. A
  cold-start burst may therefore take the full `limit` at once and each
  granted attempt expires from the log exactly `window_ms` after it was taken,
  which a fixed-window counter cannot guarantee. Every HTTP attempt, retries
  included, must take one grant through `acquire/1`.

  `pause/2` blocks the whole bucket (all callers) for the given milliseconds;
  the HTTP client uses it to honour `Retry-After` after a 429.

  This process performs no HTTP calls itself and holds no secrets or PII.
  """

  use GenServer

  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name, nil)
    {rate, opts} = Keyword.pop(opts, :rate, default_rate())

    GenServer.start_link(__MODULE__, rate, maybe_name(name) ++ opts)
  end

  defp maybe_name(nil), do: []
  defp maybe_name(name), do: [name: name]

  defp default_rate do
    Application.get_env(:ndr_rescue, :tms_rate, {30, 60_000})
  end

  @doc """
  Try to take one attempt slot. `:ok`, or `{:error, {:wait_ms, ms}}` with the
  time until a slot frees (bounded by the window length).
  """
  @spec acquire(GenServer.server()) :: :ok | {:error, {:wait_ms, non_neg_integer()}}
  def acquire(server \\ __MODULE__) do
    GenServer.call(server, :acquire)
  end

  @doc "Block the bucket globally for `ms` (Retry-After handling)."
  @spec pause(GenServer.server(), non_neg_integer()) :: :ok
  def pause(server \\ __MODULE__, ms) when is_integer(ms) and ms >= 0 do
    GenServer.call(server, {:pause, ms})
  end

  @impl true
  def init({limit, window_ms} = rate)
      when is_integer(limit) and limit > 0 and is_integer(window_ms) and window_ms > 0 do
    now = now_ms()

    # Monotonic time may be negative on some VMs, so never use a numeric
    # sentinel: anchor the pause horizon at start-up instead.
    {:ok, %{rate: rate, log: [], paused_until: now}}
  end

  @impl true
  def handle_call({:pause, ms}, _from, state) do
    t = now_ms()
    until = max(state.paused_until, t + max(ms, 1))
    {:reply, :ok, %{state | paused_until: until}}
  end

  @impl true
  def handle_call(:acquire, _from, state) do
    t = now_ms()
    %{rate: {limit, window_ms}} = state

    live = prune(state.log, t, window_ms)

    reply =
      cond do
        state.paused_until > t ->
          {:error, {:wait_ms, clamp_wait(state.paused_until - t, window_ms)}}

        length(live) < limit ->
          :ok

        true ->
          oldest = hd(live)
          {:error, {:wait_ms, clamp_wait(oldest + window_ms - t, window_ms)}}
      end

    state =
      if reply == :ok do
        %{state | log: live ++ [t]}
      else
        %{state | log: live}
      end

    {:reply, reply, state}
  end

  # The log is kept oldest-first; timestamps at or older than the window age
  # out, so each granted attempt frees capacity exactly `window_ms` later.
  defp prune(log, t, window_ms) do
    cutoff = t - window_ms
    Enum.drop_while(log, fn ts -> ts <= cutoff end)
  end

  defp clamp_wait(ms, window_ms) do
    ms |> max(1) |> min(window_ms)
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
