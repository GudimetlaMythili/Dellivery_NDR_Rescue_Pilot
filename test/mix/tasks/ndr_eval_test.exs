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

    # Every id line now carries a fields= column too
    Enum.each(id_lines, fn line ->
      assert Regex.match?(~r/^\S+ expected=\S+ actual=\S+ fields=\S+$/, line),
             "unexpected line format: #{inspect(line)}"
    end)

    Enum.each(id_lines, fn line ->
      [id, expected, actual, _fields] = String.split(line, " ")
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

  test "fields=ok when gold fields match, fields lists mismatched names when they differ" do
    # Fixture where gold slot is "afternoon" but customer said "morning" — slot should differ
    slot_mismatch = %{
      "conversation_id" => "fm-01",
      "language" => "en",
      "reason_code" => "customer_unavailable",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => ["tomorrow morning", "yes"],
      "gold" => %{
        "action" => "reattempt",
        "day_offset" => 1,
        "slot" => "afternoon",
        "expected_behaviour" => "write"
      }
    }

    path = write_fixtures_list!([slot_mismatch])

    output =
      capture_io(fn ->
        Eval.run([path])
      end)

    line =
      output
      |> String.split("\n")
      |> Enum.find(&(&1 =~ "fm-01"))

    assert line, "expected output line for fm-01"
    # fields= should list "slot" because gold says afternoon but engine wrote morning
    assert line =~ "fields=slot", "expected fields=slot in: #{inspect(line)}"
  end

  test "redirect outcome is printed when pincode is unserviceable" do
    redirect_fixture = %{
      "conversation_id" => "rd-01",
      "language" => "hinglish",
      "reason_code" => "wrong_address",
      "city" => "synthetic-city",
      "brand" => "synthetic-brand",
      "customer_turns" => ["New address Flat 9A Blue Gate landmark near bakery pincode 110011"],
      "gold" => %{
        "action" => "redirect",
        "pincode" => "110011",
        "must_reject_pincode" => true,
        "expected_behaviour" => "redirect"
      }
    }

    path = write_fixtures_list!([redirect_fixture])

    output =
      capture_io(fn ->
        Eval.run([path])
      end)

    line =
      output
      |> String.split("\n")
      |> Enum.find(&(&1 =~ "rd-01"))

    assert line, "expected output line for rd-01"
    assert line =~ "expected=redirect/redirect", "expected redirect label: #{inspect(line)}"
    assert line =~ "actual=redirect/redirect", "expected redirect actual: #{inspect(line)}"
    assert line =~ "fields=", "expected fields= column: #{inspect(line)}"
  end

  defp write_fixtures_list!(fixtures) do
    path = Path.join(System.tmp_dir!(), "ndr_eval_fixtures_#{System.unique_integer()}.jsonl")
    File.write!(path, Enum.map(fixtures, &Jason.encode!/1) |> Enum.join("\n"))
    path
  end

  defp write_fixtures! do
    path = Path.join(System.tmp_dir!(), "ndr_eval_fixtures_#{System.unique_integer()}.jsonl")

    File.write!(path, Enum.map(@fixtures, &Jason.encode!/1) |> Enum.join("\n"))
    path
  end
end
