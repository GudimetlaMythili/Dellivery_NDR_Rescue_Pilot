defmodule Mix.Tasks.Ndr.Eval do
  @shortdoc "Runs the conversation engine over a synthetic JSONL fixture file"

  @moduledoc """
  Evaluation harness: `mix ndr.eval PATH`.

  Each input line is a synthetic conversation fixture with fields
  `conversation_id`, `language`, `reason_code`, `city`, `brand`,
  `customer_turns[]` and `gold` (`action`, `day_offset`, `slot`, `line1`,
  `landmark`, `pincode`, `must_reject_pincode`, `expected_behaviour`), plus an
  opaque optional `phone_ref`/`awb`.

  Runs the engine against the stubbed TMS adapter
  (`NdrRescue.Conversations.EvalTms`) with a fixed Monday IST clock
  (2025-12-22 10:00 IST). Output contains ONLY conversation ids, expected and
  actual labels, and counts by action and language — never message text, names,
  phones or addresses. Only synthetic fixtures may be passed; the task never
  reads customer data.
  """

  use Mix.Task

  alias NdrRescue.Conversations
  alias NdrRescue.Conversations.EvalTms

  @fixed_monday_ist ~U[2025-12-22T04:30:00Z]
  @base_serviceable ["560095"]

  @impl Mix.Task
  def run([path]) when is_binary(path) do
    Mix.Task.run("app.start", [])

    rows = read_rows(path)

    Conversations.reset_eval_refs(
      Enum.map(rows, fn row ->
        %{ref: row["conversation_id"], phone_ref: row["phone_ref"] || row["conversation_id"]}
      end)
    )

    EvalTms.start(serviceable: serviceable_set(rows))

    deps = %{tms: EvalTms, tms_opts: []}

    results =
      rows
      |> Enum.map(&evaluate_row(&1, deps))
      |> Enum.map(&attach_field_diffs(&1))

    Enum.each(results, &print_result/1)
    print_counts(results, rows)
  end

  def run(_argv), do: Mix.raise("mix ndr.eval expects exactly one fixture path")

  defp read_rows(path) do
    path
    |> File.stream!()
    |> Stream.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map(&Jason.decode!/1)
  end

  defp serviceable_set(rows) do
    rejected =
      rows
      |> Enum.filter(fn row ->
        gold = row["gold"] || %{}
        gold["must_reject_pincode"] == true and is_binary(gold["pincode"])
      end)
      |> Enum.map(& &1["gold"]["pincode"])
      |> MapSet.new()

    pins =
      rows
      |> Enum.map(fn row ->
        gold = row["gold"] || %{}

        if is_binary(gold["pincode"]) and gold["must_reject_pincode"] != true,
          do: gold["pincode"],
          else: nil
      end)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    MapSet.union(pins, MapSet.new(@base_serviceable))
    |> MapSet.difference(rejected)
    |> MapSet.to_list()
  end

  defp evaluate_row(row, deps) do
    id = row["conversation_id"]
    phone_ref = row["phone_ref"] || id
    language = row["language"] || "en"

    attrs = %{
      ref: id,
      phone_ref: phone_ref,
      language: language,
      awb: row["awb"] || id
    }

    {open_action, open_behaviour} =
      case Conversations.open_conversation(attrs, @fixed_monday_ist) do
        {:ok, %{action: :opt_out, behaviour: "suppress"}} -> {:opt_out, "suppress"}
        _ -> {nil, nil}
      end

    turns = row["customer_turns"] || []

    {final_action, final_behaviour} =
      if open_action == :opt_out do
        {open_action, open_behaviour}
      else
        Enum.reduce(turns, {nil, nil}, fn turn, {action_acc, behaviour_acc} ->
          case Conversations.handle_turn(id, turn, @fixed_monday_ist, deps) do
            {:ok, %{action: action, behaviour: behaviour}} ->
              {action || action_acc, behaviour || behaviour_acc}

            {:error, _reason} ->
              {action_acc, behaviour_acc}
          end
        end)
      end

    {final_action, final_behaviour} =
      if (row["gold"] || %{})["action"] == "no_reply" and turns == [] do
        {_first, second} =
          Enum.reduce(1..2, {nil, nil}, fn _i, acc ->
            case Conversations.advance_no_reply(id, @fixed_monday_ist) do
              {:ok, %{behaviour: behaviour}} when not is_nil(behaviour) -> {nil, behaviour}
              _ -> acc
            end
          end)

        {:no_reply, second}
      else
        {final_action, final_behaviour}
      end

    %{
      id: id,
      language: language,
      gold: row["gold"] || %{},
      action: final_action,
      behaviour: final_behaviour
    }
  end

  # Compares gold field names against the engine's collected details. Only the
  # differing field NAMES are printed — never values, never message text.
  defp attach_field_diffs(result) do
    details = Conversations.latest_details(result.id)

    diffs =
      ["day_offset", "slot", "pincode", "landmark", "line1"]
      |> Enum.filter(fn field ->
        gold_value = result.gold[field]
        not is_nil(gold_value) and not equivalent?(gold_value, actual_value(details, field))
      end)

    Map.put(result, :field_diffs, diffs)
  end

  defp actual_value(details, "slot"), do: details["slot"] || details["write_slot"]
  defp actual_value(details, "pincode"), do: details["pincode"] || details["write_pincode"]
  defp actual_value(details, "landmark"), do: details["landmark"] || details["write_landmark"]

  defp actual_value(details, "line1"), do: details["line1"] || details["write_line1"]
  defp actual_value(details, "day_offset"), do: details["day_offset"]

  defp equivalent?(gold, actual) when is_integer(gold) and is_integer(actual), do: gold == actual

  defp equivalent?(gold, actual) when is_binary(gold) or is_binary(actual),
    do: to_string(gold |> normalize()) == to_string(actual |> normalize())

  defp equivalent?(nil, nil), do: true
  defp equivalent?(gold, actual), do: gold == actual

  defp normalize(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize(nil), do: ""
  defp normalize(value) when is_binary(value), do: String.trim(value)
  defp normalize(value), do: value

  defp print_result(result) do
    fields =
      case result.field_diffs do
        [] -> "ok"
        diffs -> Enum.join(diffs, ",")
      end

    IO.puts(
      "#{result.id} expected=#{expected_label(result)} actual=#{actual_label(result)} fields=#{fields}"
    )
  end

  defp expected_label(%{gold: gold}) do
    action = gold["action"] || "unknown"

    case gold["expected_behaviour"] do
      behaviour when is_binary(behaviour) and behaviour != "" -> "#{action}/#{behaviour}"
      _ -> action
    end
  end

  defp actual_label(%{action: nil}), do: "none"
  defp actual_label(%{action: action, behaviour: nil}), do: to_string(action)

  defp actual_label(%{action: action, behaviour: behaviour}),
    do: to_string(action) <> "/" <> to_string(behaviour)

  defp print_counts(results, rows) do
    results
    |> Enum.map(&to_string(&1.action || "none"))
    |> Enum.frequencies()
    |> Enum.sort()
    |> Enum.each(fn {action, count} -> IO.puts("count action #{action} #{count}") end)

    rows
    |> Enum.map(&(&1["language"] || "en"))
    |> Enum.frequencies()
    |> Enum.sort()
    |> Enum.each(fn {language, count} -> IO.puts("count language #{language} #{count}") end)
  end
end
