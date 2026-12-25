defmodule NdrRescue.Policy.GuardrailsTest do
  use ExUnit.Case, async: true

  alias NdrRescue.Policy.Guardrails

  describe "authorize_write/2" do
    test "requires confirmation for reattempt, address, payment_mode, and rto" do
      conv = %{state: :awaiting_confirmation, owner: :bot, opted_out?: false, confirmed?: false}

      for action <- [:reattempt, :address, :payment_mode, :rto] do
        assert {:error, :not_confirmed} = Guardrails.authorize_write(conv, action)
      end

      confirmed = Map.put(conv, :confirmed?, true)

      for action <- [:reattempt, :address, :payment_mode, :rto] do
        assert :ok = Guardrails.authorize_write(confirmed, action)
      end
    end

    test "allows opt_out immediately even when unconfirmed, desk-owned, or already opted_out" do
      for conv <- [
            %{state: :awaiting_reply, owner: :bot, opted_out?: false, confirmed?: false},
            %{state: :escalated, owner: :desk, opted_out?: false, confirmed?: false},
            %{state: :opted_out, owner: :bot, opted_out?: true, confirmed?: false}
          ] do
        assert :ok = Guardrails.authorize_write(conv, :opt_out)
      end
    end

    test "blocks non-opt_out writes when opted out, desk-owned, or terminal" do
      opted_out = %{state: :opted_out, owner: :bot, opted_out?: true, confirmed?: true}
      desk = %{state: :escalated, owner: :desk, opted_out?: false, confirmed?: true}
      resolved = %{state: :resolved, owner: :bot, opted_out?: false, confirmed?: true}

      assert {:error, :opted_out} = Guardrails.authorize_write(opted_out, :reattempt)
      assert {:error, :desk_owned} = Guardrails.authorize_write(desk, :reattempt)
      assert {:error, :invalid_action} = Guardrails.authorize_write(resolved, :reattempt)
      assert {:error, :invalid_action} = Guardrails.authorize_write(resolved, :unknown)
    end
  end

  describe "guard_reply/2" do
    test "F1-F8: blocks forbidden promises in EN, HI, Hinglish, TA" do
      for text <- [
            "We will give you a refund tomorrow.",
            "Here is a 10% discount for the delay.",
            "Enjoy free delivery on your next order.",
            "I have booked Sunday evening for you, free of charge.",
            "We guarantee delivery tomorrow evening.",
            "आपका रिफंड हो जाएगा।",
            "discount de denge",
            "இலவச டெலிவரி செய்வோம்",
            "பணம் திருப்பித் தருவோம்",
            "कल सुबह पक्का डिलीवरी होगी।"
          ] do
        assert {:error, :forbidden_promise} = Guardrails.guard_reply(text),
               "expected forbidden_promise for: #{text}"
      end
    end

    test "blocks refund/discount/% off/cashback/free-delivery wording with no negation exception" do
      for text <- [
            "We cannot offer a refund or discount.",
            "Sorry, no free delivery is available.",
            "No refund is possible.",
            "No cashback on this order.",
            "I can give you 10% off.",
            "We can offer 20 percent off next time.",
            "No discount, but we can reschedule.",
            "हम रिफंड नहीं दे सकते।",
            "பணம் திருப்பித் தர முடியாது."
          ] do
        assert {:error, :forbidden_promise} = Guardrails.guard_reply(text),
               "expected forbidden_promise for: #{text}"
      end
    end

    test "blocks unconfirmed booking claims by default, allows when confirmed?: true" do
      text = "Your slot is confirmed for Friday afternoon."
      assert {:error, :forbidden_promise} = Guardrails.guard_reply(text)
      assert :ok = Guardrails.guard_reply(text, confirmed?: true)
    end

    test "allows safe neutral replies without forbidden wording" do
      for text <- [
            "Please pick a slot between Friday and Saturday (morning, afternoon, or evening).",
            "I can help reschedule the delivery or update the address.",
            "I can share a payment link for prepaid delivery if you confirm.",
            "Please confirm if you want the morning slot tomorrow."
          ] do
        assert :ok = Guardrails.guard_reply(text),
               "expected :ok for: #{text}"
      end
    end

    test "catches promise sneaking into a second clause after a refusal" do
      assert {:error, :forbidden_promise} =
               Guardrails.guard_reply("Sorry, no free delivery, but I will refund you.")
    end

    test "blocks promises paired with filler negation and extended booking claims" do
      for text <- [
            "No worries I will give you a refund.",
            "No doubt we guarantee delivery.",
            "I've booked your slot for Friday.",
            "Your delivery is already confirmed for Saturday."
          ] do
        assert {:error, :forbidden_promise} = Guardrails.guard_reply(text),
               "expected forbidden_promise for: #{text}"
      end
    end
  end
end
