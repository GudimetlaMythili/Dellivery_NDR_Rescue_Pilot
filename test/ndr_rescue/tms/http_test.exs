defmodule NdrRescue.Tms.HttpTest do
  @moduledoc """
  End-to-end client behaviour against stubbed HTTP (Req.Test). Covers
  pagination, pincode serviceability, all five writes, 429 with Retry-After,
  5xx backoff, timeouts, Idempotency-Key reuse across retries, idempotent
  replays and permanent 4xx mapping. No test ever reaches the real TMS.
  """

  use ExUnit.Case, async: true

  alias NdrRescue.Tms
  alias NdrRescue.Tms.RateLimiter

  @owner :tms_http

  setup do
    limiter = start_supervised!({RateLimiter, [rate: {30, 60_000}]})

    recorder =
      start_supervised!({Agent, fn -> %{responses: [], requests: [], last: nil} end})

    opts = [
      api_key: "test-key",
      base_url: "http://tms.test",
      limiter: limiter,
      max_attempts: 4,
      backoff_base_ms: 1,
      req_opts: [plug: {Req.Test, @owner}]
    ]

    {:ok, opts: opts, limiter: limiter, recorder: recorder}
  end

  # -- recorder-backed stubbing ---------------------------------------------

  defp serve(recorder) do
    Req.Test.stub(@owner, fn conn ->
      response =
        Agent.get_and_update(recorder, fn state ->
          request = %{
            method: conn.method,
            path: conn.request_path,
            query: conn.query_string,
            headers: conn.req_headers,
            at: System.monotonic_time(:millisecond)
          }

          state = %{state | requests: [request | state.requests]}

          case state.responses do
            [next | rest] ->
              {next, %{state | responses: rest, last: next}}

            [] ->
              {state.last || {:resp, 200, write_response(), []}, state}
          end
        end)

      case response do
        {:resp, status, body, resp_headers} ->
          conn =
            Enum.reduce([{"content-type", "application/json"} | resp_headers], conn, fn {name,
                                                                                         value},
                                                                                        acc ->
              Plug.Conn.put_resp_header(acc, name, value)
            end)

          Plug.Conn.send_resp(conn, status, Jason.encode!(body))

        {:transport_error, reason} ->
          Req.Test.transport_error(conn, reason)
      end
    end)
  end

  defp responses(recorder, list) do
    Agent.update(recorder, fn state -> %{state | responses: list, last: nil} end)
    serve(recorder)
  end

  defp ok(body, resp_headers \\ []) do
    {:resp, 200, body, resp_headers}
  end

  defp fail(status, body, resp_headers \\ []) do
    {:resp, status, body, resp_headers}
  end

  defp requests(recorder) do
    recorder |> Agent.get(fn state -> state.requests end) |> Enum.reverse()
  end

  defp header(request, name) do
    Enum.find_value(request.headers, fn {k, v} -> String.downcase(k) == name && v end)
  end

  defp write_response(extra \\ %{}) do
    Map.merge(
      %{
        "awb" => "AWB1",
        "status" => "scheduled",
        "next_attempt" => nil,
        "payment_link" => nil,
        "payment_mode" => "cod",
        "opted_out" => false,
        "address" => %{"city" => "c", "line1" => "l", "pincode" => "560001"}
      },
      extra
    )
  end

  # -- listing and pincode ---------------------------------------------------

  test "list_ndrs paginates forward and reports the end via nil", %{opts: opts, recorder: rec} do
    responses(rec, [
      ok(%{
        "data" => [%{"ndr_id" => "n1"}, %{"ndr_id" => "n2"}],
        "next_page" => 2,
        "page" => 1,
        "per_page" => 50,
        "total" => 51
      }),
      ok(%{"data" => [], "next_page" => nil, "page" => 2, "per_page" => 50, "total" => 0})
    ])

    assert {:ok, {items, next_cursor}} = Tms.list_ndrs(nil, opts)
    assert items == [%{"ndr_id" => "n1"}, %{"ndr_id" => "n2"}]
    assert next_cursor == 2

    assert {:ok, {[], nil}} = Tms.list_ndrs(next_cursor, opts)

    assert [%{path: "/v1/ndr"}, %{path: "/v1/ndr"}] =
             Enum.map(requests(rec), &Map.take(&1, [:path]))
  end

  test "list_ndrs requests open status and per_page=50 with the page cursor", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [
      ok(%{"data" => [], "next_page" => nil, "page" => 3, "per_page" => 50, "total" => 0})
    ])

    assert {:ok, {[], nil}} = Tms.list_ndrs(3, opts)

    req = hd(requests(rec))
    assert req.method == "GET"
    assert req.path == "/v1/ndr"
    assert req.query =~ "per_page=50"
    assert req.query =~ "page=3"
    assert req.query =~ "status=open"
  end

  test "check_pincode decides on serviceable, never on valid", %{opts: opts, recorder: rec} do
    responses(rec, [
      ok(%{"pincode" => "560001", "serviceable" => false, "valid" => true}),
      ok(%{"pincode" => "560095", "serviceable" => true, "valid" => true})
    ])

    assert {:ok, :unserviceable} = Tms.check_pincode("560001", opts)
    assert {:ok, :serviceable} = Tms.check_pincode("560095", opts)

    assert [%{path: "/v1/pincodes/560001"}, %{path: "/v1/pincodes/560095"}] =
             Enum.map(requests(rec), &Map.take(&1, [:path]))
  end

  test "check_pincode rejects malformed pincodes without any HTTP call", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [ok(%{"serviceable" => true})])

    assert {:error, :invalid_pincode} = Tms.check_pincode("099999", opts)
    assert {:error, :invalid_pincode} = Tms.check_pincode("56000", opts)
    assert {:error, :invalid_pincode} = Tms.check_pincode("5600010", opts)
    assert [] == requests(rec)
  end

  # -- writes ---------------------------------------------------------------

  test "submit_reattempt posts the slot with the caller's Idempotency-Key", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [
      ok(write_response(%{"next_attempt" => %{"date" => "2025-12-26", "slot" => "morning"}}))
    ])

    assert {:ok, ack} = Tms.submit_reattempt("AWB1", "2025-12-26", "morning", "ndr_key_a", opts)
    assert ack.awb == "AWB1"
    assert ack.next_attempt == %{"date" => "2025-12-26", "slot" => "morning"}
    assert ack.replayed == false

    req = hd(requests(rec))
    assert req.method == "POST"
    assert req.path == "/v1/shipments/AWB1/reattempt"
    assert header(req, "idempotency-key") == "ndr_key_a"
    assert header(req, "authorization") == "Bearer test-key"
  end

  test "submit_address, payment_mode, rto and opt_out target their endpoints", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [
      ok(write_response()),
      ok(write_response(%{"payment_link" => "https://pay.test/x", "payment_mode" => "prepaid"})),
      ok(write_response(%{"status" => "rto"})),
      ok(write_response(%{"opted_out" => true, "status" => "opted_out"}))
    ])

    assert {:ok, ack} =
             Tms.submit_address("AWB1", "12 MG Road", "near bakery", "560095", "k1", opts)

    assert ack.replayed == false

    assert {:ok, ack2} = Tms.submit_payment_mode("AWB1", "prepaid", "k2", opts)
    assert ack2.payment_link == "https://pay.test/x"
    assert ack2.payment_mode == "prepaid"

    assert {:ok, ack3} = Tms.submit_rto("AWB1", "never_ordered", "k3", opts)
    assert ack3.status == "rto"

    assert {:ok, ack4} = Tms.submit_opt_out("AWB1", "k4", opts)
    assert ack4.opted_out == true

    assert [
             %{path: "/v1/shipments/AWB1/address"},
             %{path: "/v1/shipments/AWB1/payment-mode"},
             %{path: "/v1/shipments/AWB1/rto"},
             %{path: "/v1/shipments/AWB1/opt-out"}
           ] = Enum.map(requests(rec), &Map.take(&1, [:path]))
  end

  test "a missing Idempotency-Key is rejected before any request", %{opts: opts, recorder: rec} do
    responses(rec, [ok(write_response())])

    assert {:error, {:client_error, 0, "missing_idempotency_key"}} =
             Tms.submit_opt_out("AWB1", "", opts)

    assert [] == requests(rec)
  end

  # -- retries --------------------------------------------------------------

  test "429 honours Retry-After, pauses the shared limiter and reuses the key", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [
      fail(429, %{}, [{"retry-after", "1"}]),
      ok(write_response())
    ])

    assert {:ok, ack} = Tms.submit_reattempt("AWB1", "2025-12-27", "afternoon", "ndr_key_r", opts)
    assert ack.replayed == false

    reqs = requests(rec)
    assert length(reqs) == 2

    assert reqs |> Enum.map(fn req -> header(req, "idempotency-key") end) |> Enum.uniq() ==
             ["ndr_key_r"]

    # Retry-After: the retried attempt is spaced by at least the advertised
    # second (plus limiter pause and backoff), never fired immediately.
    [first, second] = reqs
    assert second.at - first.at >= 800
  end

  test "5xx is retried with bounded backoff and the same key, then succeeds", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [
      fail(500, %{"error" => %{"code" => "boom"}}),
      fail(503, %{"error" => %{"code" => "unavailable"}}),
      ok(write_response(%{"payment_mode" => "prepaid"}))
    ])

    assert {:ok, ack} = Tms.submit_payment_mode("AWB1", "prepaid", "ndr_key_5", opts)
    assert ack.payment_mode == "prepaid"

    reqs = requests(rec)
    assert length(reqs) == 3

    assert reqs |> Enum.map(fn req -> header(req, "idempotency-key") end) |> Enum.uniq() ==
             ["ndr_key_5"]
  end

  test "exhausted 5xx retries return a transient error without payload data", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [fail(500, %{"error" => %{"code" => "boom", "message" => "phone 9999999999"}})])

    assert {:error, {:transient, 500}} =
             Tms.submit_rto("AWB1", "never_ordered", "k", Keyword.put(opts, :max_attempts, 2))

    assert length(requests(rec)) == 2
  end

  test "timeouts retry and succeed; exhausted timeouts classify as :timeout", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [{:transport_error, :timeout}, ok(write_response())])

    assert {:ok, _ack} = Tms.submit_reattempt("AWB1", "2025-12-28", "evening", "ndr_key_t", opts)
    assert length(requests(rec)) == 2

    responses(rec, [{:transport_error, :timeout}])

    assert {:error, :timeout} =
             Tms.submit_address(
               "AWB1",
               "12 MG Road",
               nil,
               "560095",
               "k",
               Keyword.put(opts, :max_attempts, 1)
             )
  end

  # -- idempotency and errors -----------------------------------------------

  test "an idempotent replay is surfaced through replayed: true", %{opts: opts, recorder: rec} do
    responses(rec, [
      ok(write_response(), [{"idempotent-replay", "1"}]),
      ok(write_response())
    ])

    assert {:ok, %{replayed: true}} = Tms.submit_opt_out("AWB1", "k1", opts)
    assert {:ok, %{replayed: false}} = Tms.submit_opt_out("AWB2", "k2", opts)
  end

  test "non-429 4xx maps to a permanent client error carrying only the static code", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [
      fail(422, %{
        "error" => %{"code" => "NOT_SERVICEABLE", "message" => "phone 9999999999 pincode 560001"}
      }),
      fail(409, %{"error" => %{"code" => "conflict", "message" => "no key"}})
    ])

    assert {:error, {:client_error, 422, "NOT_SERVICEABLE"}} =
             Tms.submit_address("AWB1", "12 MG Road", "bakery", "560001", "k", opts)

    assert {:error, {:client_error, 409, "conflict"}} =
             Tms.submit_reattempt("AWB1", "2025-12-29", "morning", "k", opts)
  end

  test "a blank or missing API key fails closed as :auth before any request", %{
    opts: opts,
    recorder: rec
  } do
    responses(rec, [ok(write_response())])

    blank = opts |> Keyword.put(:api_key, "") |> Keyword.put(:req_opts, [])
    assert {:error, :auth} = Tms.list_ndrs(nil, blank)
    assert {:error, :auth} = Tms.submit_opt_out("AWB1", "k", blank)
    assert [] == requests(rec)
  end
end
