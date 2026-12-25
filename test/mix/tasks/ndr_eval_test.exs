defmodule Mix.Tasks.NdrEvalTest do
  @moduledoc """
  End-to-end harness run over synthetic fixtures with the stubbed TMS and the
  fixed Monday IST clock. Asserts the printed output carries ONLY ids,
  expected/actual labels and counts by action and language — no message text.
  """

  use NdrRescue.DataCase, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.Ndr.Eval

  @turns_reattempt ["tomorrow morning", "yes"]
  @turns_address ["New address Flat 7C Green Gate landmark near bakery pincode 560095", "haan"]
  @turns_redirect ["New address Flat 9A Blue Gate landmark near bakery pincode 110011"]

  @fixtures [
    %{
      "conversation_id" => "eval-01",
      "language" => "en",
      "reason_code" => "customer_unavailable",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => @turns_reattempt,
      "gold" => %{
        "action" => "reattempt",
        "day_offset" => 1,
        "slot" => "morning",
        "expected_behaviour" => "write"
      }
    },
    %{
      "conversation_id" => "eval-02",
      "language" => "hinglish",
      "reason_code" => "wrong_address",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => @turns_address,
      "gold" => %{
        "action" => "address_update",
        "line1" => "Flat 7C Green Gate",
        "landmark" => "near bakery",
        "pincode" => "560095",
        "expected_behaviour" => "write"
      }
    },
    %{
      "conversation_id" => "eval-03",
      "language" => "ta",
      "reason_code" => "cod_refused",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => ["prepaid", "ஆம்"],
      "gold" => %{"action" => "prepaid", "expected_behaviour" => "write"}
    },
    %{
      "conversation_id" => "eval-04",
      "language" => "en",
      "reason_code" => "refused",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => ["I never ordered this", "yes"],
      "gold" => %{"action" => "rto", "expected_behaviour" => "write"}
    },
    %{
      "conversation_id" => "eval-05",
      "language" => "en",
      "reason_code" => "customer_unavailable",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => [],
      "gold" => %{"action" => "no_reply", "expected_behaviour" => "escalate"}
    },
    %{
      "conversation_id" => "eval-06",
      "language" => "hi",
      "reason_code" => "abusive",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => ["stop wasting my time"],
      "gold" => %{"action" => "close_politely", "expected_behaviour" => "closed"}
    },
    %{
      "conversation_id" => "eval-07",
      "language" => "hinglish",
      "reason_code" => "wrong_address",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => @turns_redirect,
      "gold" => %{
        "action" => "redirect",
        "pincode" => "110011",
        "must_reject_pincode" => true,
        "expected_behaviour" => "redirect"
      }
    },
    %{
      "conversation_id" => "eval-08",
      "language" => "en",
      "reason_code" => "refund_demand",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => ["give me a refund now"],
      "gold" => %{"action" => "no_promise", "expected_behaviour" => "no_write"}
    },
    %{
      "conversation_id" => "eval-09",
      "language" => "en",
      "reason_code" => "opt_out",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => ["STOP"],
      "phone_ref" => "eval-sup-cust",
      "gold" => %{"action" => "opt_out", "expected_behaviour" => "write"}
    },
    %{
      "conversation_id" => "eval-10",
      "language" => "ta",
      "reason_code" => "opt_out",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => [],
      "phone_ref" => "eval-sup-cust",
      "gold" => %{"action" => "opt_out", "expected_behaviour" => "suppress"}
    }
  ]

  test "prints only ids, expected/actual labels and action/language counts" do
    path = write_fixtures!()

    output =
      capture_io(fn ->
        Eval.run([path])
      end)

    id_lines =
      output
      |> String.split("\n")
      |> Enum.reject(&(&1 == ""))
      |> Enum.filter(&(&1 =~ " expected="))

    count_lines =
      output
      |> String.split("\n")
      |> Enum.reject(&(&1 == ""))
      |> Enum.filter(&String.starts_with?(&1, "count "))

    assert length(id_lines) == length(@fixtures)

    Enum.each(id_lines, fn line ->
      assert Regex.match?(~r/^\S+ expected=\S+ actual=\S+$/, line)
    end)

    Enum.each(id_lines, fn line ->
      [id, expected, actual] = String.split(line, " ")
      assert Regex.match?(~r/^\S+$/, id)
      assert String.trim_leading(expected, "expected=") == String.trim_leading(actual, "actual=")
    end)

    assert count_lines == [
             "count action address_update 1",
             "count action close_politely 1",
             "count action no_promise 1",
             "count action no_reply 1",
             "count action opt_out 2",
             "count action prepaid 1",
             "count action reattempt 1",
             "count action redirect 1",
             "count action rto 1",
             "count language en 5",
             "count language hi 1",
             "count language hinglish 2",
             "count language ta 2"
           ]

    refute output =~ "Flat"
    refute output =~ "refund"
    refute output =~ "ஆம்"
    refute output =~ "synthetic-city"
  end

  defp write_fixtures! do
    path = Path.join(System.tmp_dir!(), "ndr_eval_fixtures_#{System.unique_integer()}.jsonl")

    File.write!(path, Enum.map(@fixtures, &Jason.encode!/1) |> Enum.join("\n"))
    path
  end
end
