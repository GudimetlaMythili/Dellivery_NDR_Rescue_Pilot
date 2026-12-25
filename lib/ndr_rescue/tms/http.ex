defmodule NdrRescue.Tms.Http do
  @moduledoc """
  Req-based TMS adapter implementing `NdrRescue.Tms.Client` against the probed
  sandbox contract (`docs/TMS_API.md`):

  - `GET /v1/ndr` with `status`/`page`/`per_page` (50 per page, forward
    pagination until `next_page` is null).
  - `GET /v1/pincodes/{pincode}`; serviceability is decided by the
    `serviceable` flag only, never by `valid` (format check).
  - Writes `POST /v1/shipments/{awb}/{reattempt|address|payment-mode|rto|opt-out}`,
    each requiring an `Idempotency-Key` header supplied by the caller.

  Retry policy: one shared `NdrRescue.Tms.RateLimiter` token per HTTP attempt
  (retries included). `429` pauses the limiter for the parsed `Retry-After`
  plus jitter, then retries with the same Idempotency-Key. `5xx`, timeouts and
  network errors use bounded exponential backoff with jitter. Non-429 `4xx`
  errors are permanent. All attempts for one operation reuse the caller's
  Idempotency-Key unchanged; the client never derives keys.

  PII discipline: request bodies and list responses contain customer data and
  URLs embed AWBs/pincodes, so nothing from requests or responses is logged
  and returned errors carry only statuses, static error codes and atoms.
  The bearer key never appears in errors either.
  """

  @behaviour NdrRescue.Tms.Client

  alias NdrRescue.Tms.RateLimiter

  @default_base_url "https://d2fx6o52qv8n2b.cloudfront.net"
  @per_page 50
  @default_max_attempts 4
  @default_backoff_base_ms 250
  @backoff_cap_ms 10_000
  @default_retry_after_ms 2_000
  @limiter_wait_cap_ms 5_000
  @pause_cap_ms 30_000
  @max_limiter_waits 600

  @impl true
  def list_ndrs(cursor, opts \\ []) when is_nil(cursor) or is_integer(cursor) do
    status = Keyword.get(opts, :status, "open")
    query = [{"status", status}, {"page", cursor || 1}, {"per_page", @per_page}]

    case request(:get, "/v1/ndr", nil, [], opts, query) do
      {:ok, %{body: body}} ->
        {:ok, {body["data"] || [], body["next_page"]}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def check_pincode(pincode, opts \\ []) do
    with :ok <- validate_pincode_format(pincode),
         {:ok, %{body: body}} <-
           request(:get, "/v1/pincodes/#{pincode}", nil, [], opts, []) do
      case body["serviceable"] do
        true -> {:ok, :serviceable}
        false -> {:ok, :unserviceable}
        _other -> {:error, :unknown}
      end
    end
  end

  @impl true
  def submit_reattempt(awb, date_ist, slot, key, opts \\ []) do
    body = %{date: date_ist, slot: slot}

    body =
      case Keyword.get(opts, :note) do
        note when is_binary(note) and note != "" -> Map.put(body, :note, note)
        _ -> body
      end

    write("/v1/shipments/#{awb}/reattempt", body, key, opts)
  end

  @impl true
  def submit_address(awb, house, landmark, pincode, key, opts \\ []) do
    body = %{line1: house, pincode: pincode}

    body =
      case landmark do
        landmark when is_binary(landmark) and landmark != "" -> Map.put(body, :landmark, landmark)
        _ -> body
      end

    write("/v1/shipments/#{awb}/address", body, key, opts)
  end

  @impl true
  def submit_payment_mode(awb, mode, key, opts \\ []) do
    write("/v1/shipments/#{awb}/payment-mode", %{mode: mode}, key, opts)
  end

  @impl true
  def submit_rto(awb, reason_code, key, opts \\ []) do
    write("/v1/shipments/#{awb}/rto", %{reason: reason_code}, key, opts)
  end

  @impl true
  def submit_opt_out(awb, key, opts \\ []) do
    write("/v1/shipments/#{awb}/opt-out", %{}, key, opts)
  end

  # -- request machinery ----------------------------------------------------

  defp write(path, body, key, opts) when is_binary(key) and key != "" do
    case request(:post, path, body, [{"idempotency-key", key}], opts, []) do
      {:ok, result} -> {:ok, ack(result)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp write(_path, _body, _key, _opts),
    do: {:error, {:client_error, 0, "missing_idempotency_key"}}

  defp ack(%{body: body, replayed: replayed}) do
    %{
      awb: body["awb"],
      status: body["status"],
      next_attempt: body["next_attempt"],
      payment_link: body["payment_link"],
      payment_mode: body["payment_mode"],
      opted_out: body["opted_out"],
      address: body["address"],
      replayed: replayed
    }
  end

  defp request(method, path, body, extra_headers, opts, query) do
    api_key = opt(opts, :api_key, :tms_api_key)

    if is_binary(api_key) and api_key != "" do
      headers = [{"authorization", "Bearer " <> api_key}] ++ extra_headers
      run(method, path, body, headers, query, opts, 1, 0)
    else
      {:error, :auth}
    end
  end

  defp run(method, path, body, headers, query, opts, attempt, waits) do
    if attempt > max_attempts(opts) or waits > @max_limiter_waits do
      {:error, :unknown}
    else
      attempt(method, path, body, headers, query, opts, attempt, waits)
    end
  end

  defp attempt(method, path, body, headers, query, opts, attempt, waits) do
    case RateLimiter.acquire(limiter(opts)) do
      {:error, {:wait_ms, ms}} ->
        Process.sleep(min(ms, @limiter_wait_cap_ms))
        run(method, path, body, headers, query, opts, attempt, waits + 1)

      :ok ->
        case issue(method, path, body, headers, query, opts) do
          {:ok, result} ->
            {:ok, result}

          {:error, reason} ->
            {:error, reason}

          {:retry, reason} ->
            if attempt >= max_attempts(opts) do
              {:error, exhausted(reason)}
            else
              backoff(reason, attempt, opts)
              run(method, path, body, headers, query, opts, attempt + 1, waits)
            end
        end
    end
  end

  defp issue(method, path, body, headers, query, opts) do
    req_opts = [
      method: method,
      url: base_url(opts) <> path,
      headers: headers,
      retry: false,
      receive_timeout: Keyword.get(opts, :receive_timeout, 15_000)
    ]

    req_opts =
      if is_map(body) do
        req_opts ++ [json: body]
      else
        req_opts
      end

    req_opts =
      if query != [] do
        req_opts ++ [params: query]
      else
        req_opts
      end

    req_opts = req_opts ++ req_extra(opts)

    case Req.request(req_opts) do
      {:ok, %Req.Response{status: status} = resp} when status in 200..299 ->
        {:ok, %{body: resp.body, replayed: replayed?(resp.headers)}}

      {:ok, %Req.Response{status: 429, headers: headers}} ->
        {:retry, {:rate_limited, retry_after_ms(headers, opts)}}

      {:ok, %Req.Response{status: status}} when status >= 500 ->
        {:retry, {:transient, status}}

      {:ok, %Req.Response{status: 401}} ->
        {:error, :auth}

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, {:client_error, status, error_code(body)}}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:retry, :timeout}

      {:error, %Req.TransportError{reason: reason}} ->
        {:retry, {:network, reason}}
    end
  end

  defp replayed?(headers) do
    Enum.any?(headers, fn {name, _} -> String.downcase(name) == "idempotent-replay" end)
  end

  defp error_code(body) when is_map(body) do
    case body["error"] do
      %{"code" => code} when is_binary(code) -> code
      _ -> nil
    end
  end

  defp error_code(_body), do: nil

  # Retry-After may be delta-seconds or an HTTP-date; only delta-seconds is
  # parsed without extra dependencies, anything else falls back to the default.
  defp retry_after_ms(headers, opts) do
    default =
      opt(opts, :retry_after_default_ms, :tms_retry_after_default_ms, @default_retry_after_ms)

    value =
      Enum.find_value(headers, fn {name, value} ->
        String.downcase(name) == "retry-after" && value
      end)

    # Req represents repeated header values as lists; tolerate both shapes.
    value =
      case value do
        [v | _] when is_binary(v) -> v
        v when is_binary(v) -> v
        _ -> nil
      end

    case value && Integer.parse(value) do
      {seconds, ""} -> max(seconds, 0) * 1000
      _ -> default
    end
  end

  defp backoff({:rate_limited, wait_ms}, _attempt, opts) do
    jitter = jitter(backoff_base(opts))
    pause_ms = min(wait_ms + jitter, @pause_cap_ms)
    sleep_cap = Keyword.get(opts, :retry_after_sleep_cap_ms, @pause_cap_ms)
    RateLimiter.pause(limiter(opts), pause_ms)
    Process.sleep(min(pause_ms, sleep_cap))
  end

  defp backoff(:timeout, attempt, opts) do
    Process.sleep(delay(attempt, opts))
  end

  defp backoff({:transient, _status}, attempt, opts) do
    Process.sleep(delay(attempt, opts))
  end

  defp backoff({:network, _reason}, attempt, opts) do
    Process.sleep(delay(attempt, opts))
  end

  defp delay(attempt, opts) do
    base = backoff_base(opts)
    exponential = base * Integer.pow(2, attempt - 1)
    min(exponential + jitter(base), @backoff_cap_ms)
  end

  defp jitter(base), do: min(:rand.uniform(max(base, 1)), 250)

  defp exhausted({:rate_limited, wait_ms}), do: {:rate_limited, wait_ms}
  defp exhausted({:transient, status}), do: {:transient, status}
  defp exhausted(:timeout), do: :timeout
  defp exhausted({:network, reason}), do: {:network_error, reason}

  defp validate_pincode_format(pincode) do
    if is_binary(pincode) and Regex.match?(~r/^[1-8][0-9]{5}$/, pincode) do
      :ok
    else
      {:error, :invalid_pincode}
    end
  end

  defp limiter(opts), do: Keyword.get(opts, :limiter, NdrRescue.Tms.RateLimiter)

  defp base_url(opts), do: opt(opts, :base_url, :tms_base_url, @default_base_url)

  defp max_attempts(opts), do: opt(opts, :max_attempts, :tms_max_attempts, @default_max_attempts)

  defp backoff_base(opts),
    do: opt(opts, :backoff_base_ms, :tms_backoff_base_ms, @default_backoff_base_ms)

  defp req_extra(opts),
    do: Keyword.get(opts, :req_opts) || Application.get_env(:ndr_rescue, :tms_req_opts) || []

  defp opt(opts, key, app_key, default \\ nil) do
    Keyword.get(opts, key) || Application.get_env(:ndr_rescue, app_key) || default
  end
end
