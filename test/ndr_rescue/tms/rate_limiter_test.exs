defmodule NdrRescue.Tms.RateLimiterTest do
  @moduledoc """
  Shared limiter: hard sliding-window ceiling over every granted attempt,
  including cold-start bursts and retries, plus Retry-After pauses.
  Uses short windows so behaviour is observable without real waiting.
  """

  use ExUnit.Case, async: true

  alias NdrRescue.Tms.RateLimiter

  test "grants a cold-start burst up to the limit, then reports a bounded wait" do
    limiter = start_limiter!({3, 200})

    assert RateLimiter.acquire(limiter) == :ok
    assert RateLimiter.acquire(limiter) == :ok
    assert RateLimiter.acquire(limiter) == :ok

    assert {:error, {:wait_ms, ms}} = RateLimiter.acquire(limiter)
    assert ms > 0
    assert ms <= 200
  end

  test "grants release one-by-one as their own window ages out, not on fixed ticks" do
    limiter = start_limiter!({2, 150})

    assert RateLimiter.acquire(limiter) == :ok
    assert RateLimiter.acquire(limiter) == :ok
    assert {:error, {:wait_ms, _}} = RateLimiter.acquire(limiter)

    # Both grants expire ~150 ms after they were taken; a fixed-window
    # counter reset only at full-window boundaries could not pass the next
    # two grants immediately followed by another wait.
    Process.sleep(160)

    assert RateLimiter.acquire(limiter) == :ok
    assert RateLimiter.acquire(limiter) == :ok
    assert {:error, {:wait_ms, ms}} = RateLimiter.acquire(limiter)
    assert ms > 0
    assert ms <= 150
  end

  test "never exceeds the limit inside any rolling window" do
    limit = 5
    window = 500
    limiter = start_limiter!({limit, window})

    grants =
      for _ <- 1..12 do
        at = System.monotonic_time(:millisecond)
        result = RateLimiter.acquire(limiter)
        Process.sleep(90)
        {at, result}
      end

    for {at, :ok} <- grants do
      recent = count_in_window(grants, at, window)
      assert recent <= limit, "rolling #{window} ms window ending at #{at} held #{recent} grants"
    end

    assert Enum.count(grants, fn {_at, result} -> result == :ok end) >= limit
    assert Enum.count(grants, fn {_at, result} -> match?({:error, {:wait_ms, _}}, result) end) > 0
  end

  test "pause blocks every caller until it elapses, without touching grants" do
    limiter = start_limiter!({2, 200})

    assert RateLimiter.acquire(limiter) == :ok
    RateLimiter.pause(limiter, 40)

    assert {:error, {:wait_ms, ms}} = RateLimiter.acquire(limiter)
    assert ms > 0
    assert ms <= 200

    Process.sleep(60)
    assert RateLimiter.acquire(limiter) == :ok
  end

  defp start_limiter!(rate) do
    start_supervised!({RateLimiter, [rate: rate]})
  end

  defp count_in_window(grants, at, window) do
    grants
    |> Enum.count(fn {grant_at, result} -> result == :ok and grant_at >= at - window and grant_at <= at end)
  end
end
