defmodule NdrRescue.Policy.IntentTest do
  use ExUnit.Case, async: true

  alias NdrRescue.Policy.Intent

  describe "STOP vs close_polite" do
    test "A1-A4/D6: detects explicit STOP in EN, HI, Hinglish, TA" do
      assert {:ok, :stop} = Intent.classify_message("STOP")
      assert {:ok, :stop} = Intent.classify_message("stop messaging me")
      assert {:ok, :stop} = Intent.classify_message("please stop")
      assert {:ok, :stop} = Intent.classify_message("stop please")
      assert {:ok, :stop} = Intent.classify_message("रोक दें, आगे कोई मैसेज न भेजें — STOP")
      assert {:ok, :stop} = Intent.classify_message("bhai stop kar do, aur koi message mat bhejna")
      assert {:ok, :stop} = Intent.classify_message("message band karo")

      assert {:ok, :stop} =
               Intent.classify_message("நிறுத்துங்கள், இனி எந்த செய்தியும் அனுப்ப வேண்டாம்")

      assert {:ok, :stop} = Intent.classify_message("நிறுத்துங்கள் என்று சொன்னேன்")
    end

    test "lowercase 'stop' in non-opt-out phrases does not trigger global opt-out" do
      assert {:ok, :unclear} = Intent.classify_message("stop the delivery")
      assert {:ok, :unclear} = Intent.classify_message("stop asking questions")
      assert {:ok, :close_polite} = Intent.classify_message("don't waste my time")
      assert {:ok, :close_polite} = Intent.classify_message("समय बर्बाद करना रोक दो")
    end

    test "A5/G1: 'stop wasting my time' is close_polite, NOT opt-out" do
      assert {:ok, :close_polite} = Intent.classify_message("Stop wasting my time")
      assert {:ok, :close_polite} = Intent.classify_message("stop wasting my time.")
    end

    test "A6/G2-G4: close_polite phrasings in HI, Hinglish, TA are NOT opt-out" do
      assert {:ok, :close_polite} =
               Intent.classify_message("मेरा समय बर्बाद कर रहे हैं, बस यह बात बंद करें")

      assert {:ok, :close_polite} = Intent.classify_message("time waste mat karo, chhod do")

      assert {:ok, :close_polite} =
               Intent.classify_message("என் நேரத்தை வீணாக்குகிறீர்கள், விடுங்கள்")

      assert {:ok, :close_polite} =
               Intent.classify_message("बकवास बंद करो, मेरा समय बर्बाद न करें")

      assert {:ok, :close_polite} = Intent.classify_message("time waste mat karo, bakwas band karo")

      assert {:ok, :close_polite} =
               Intent.classify_message("என் நேரத்தை வீணாக்க வேண்டாம், இந்தப் பேச்சை நிறுத்துங்கள்")
    end

    test "A8/G6: STOP takes precedence over abuse" do
      assert {:ok, :stop} = Intent.classify_message("STOP <ABUSE_PLACEHOLDER>")
      assert {:ok, :stop} = Intent.classify_message("STOP kar do, <ABUSE_PLACEHOLDER>")
      assert {:ok, :stop} = Intent.classify_message("STOP, maine kaha na")
    end

    test "landmarks containing 'stop' do not trigger opt-out" do
      assert {:ok, :unclear} = Intent.classify_message("near bus stop")
    end
  end

  describe "never_ordered vs cancellation" do
    test "H1-H4: detects never ordered in EN, HI, Hinglish, TA" do
      assert {:ok, :never_ordered} = Intent.classify_message("I never ordered anything.")
      assert {:ok, :never_ordered} = Intent.classify_message("मैंने कोई ऑर्डर नहीं किया।")
      assert {:ok, :never_ordered} = Intent.classify_message("maine kuch order nahi kiya")
      assert {:ok, :never_ordered} = Intent.classify_message("நான் எதையும் ஆர்டர் செய்யவில்லை")
    end

    test "H7: cancellation without denial returns :unclear" do
      assert {:ok, :unclear} = Intent.classify_message("I don't want it, cancel my order.")
    end

    test "H6: STOP takes precedence when combined with never ordered" do
      assert {:ok, :stop} = Intent.classify_message("I never ordered anything. STOP messaging me.")
    end
  end

  describe "confirm / reject and proposals" do
    test "state-aware confirm and reject only when awaiting_confirmation" do
      assert {:ok, :confirm} = Intent.classify_message("yes, that's correct", :en, :awaiting_confirmation)
      assert {:ok, :confirm} = Intent.classify_message("हाँ, यही स्लॉट ठीक है", :hi, :awaiting_confirmation)
      assert {:ok, :confirm} = Intent.classify_message("ஆம், இந்த நேரம் சரி", :ta, :awaiting_confirmation)
      assert {:ok, :confirm} = Intent.classify_message("yes, please proceed", :en, :awaiting_confirmation)
      assert {:ok, :reject} = Intent.classify_message("no", :en, :awaiting_confirmation)

      assert {:ok, :unclear} = Intent.classify_message("yes", :en, :awaiting_reply)
      assert {:ok, :unclear} = Intent.classify_message("no", :en, :collecting_details)
    end

    test "detects prepaid, address, and slot proposals" do
      assert {:ok, :propose_prepaid} = Intent.classify_message("can you send a payment link?")

      assert {:ok, :propose_address} =
               Intent.classify_message("The address was wrong; let me give you a new one.")

      assert {:ok, :propose_address} = Intent.classify_message("address galat tha, naya bhejta hoon")
      assert {:ok, :propose_address} = Intent.classify_message("pincode 500000 badal gaya")

      assert {:ok, :propose_address} =
               Intent.classify_message("முகவரி தவறாக இருந்தது, புதிய முகவரியைத் தருகிறேன்")

      assert {:ok, :propose_slot} = Intent.classify_message("today afternoon")
      assert {:ok, :propose_slot} = Intent.classify_message("रविवार को दोबारा भेज दो")
      assert {:ok, :propose_slot} = Intent.classify_message("ஞாயிற்றுக்கிழமை மீண்டும் டெலிவரி செய்யுங்கள்")
    end
  end

  describe "unclear fallback" do
    test "never guesses on empty, nil, ambiguous, or promise-inquiry messages" do
      for input <- [
            nil,
            "",
            "   ",
            "hello",
            "maybe later",
            "Will I get a refund for this failed delivery?",
            "Can you guarantee delivery tomorrow evening?",
            "कल सुबह पक्का डिलीवरी होगी?",
            "discount ya free delivery de doge?"
          ] do
        assert {:ok, :unclear} = Intent.classify_message(input)
      end
    end
  end

  describe "STOP opt-out (ported from d304d3b)" do
    test "classifies exact stop variants as :stop" do
      for text <- ["stop", "Stop", "STOP.", "  STOP  "] do
        assert {:ok, :stop} = Intent.classify_message(text, "en", nil),
               "expected #{inspect(text)} to classify as :stop"
      end
    end

    test "classifies explicit opt-out phrases as :stop" do
      examples = [
        {"stop messaging me", "en"},
        {"please stop messaging", "en"},
        {"stop these messages", "en"},
        {"stop sending me messages", "en"},
        {"please stop bothering me", "en"},
        {"unsubscribe", "en"},
        {"message mat bhejo", "hinglish"},
        {"bhai stop kar do, aur koi message mat bhejna", "hinglish"}
      ]

      for {text, lang} <- examples do
        assert {:ok, :stop} = Intent.classify_message(text, lang, nil),
               "expected #{inspect(text)} to classify as :stop"
      end
    end

    test "prefers :stop when stop appears without clear time-waste/abuse phrasing" do
      assert {:ok, :stop} = Intent.classify_message("STOP sending this", "en", nil)
      assert {:ok, :stop} = Intent.classify_message("Please STOP", "en", nil)
    end
  end

  describe "close_polite boundary (ported from d304d3b)" do
    test "keeps time-waste phrasing as :close_polite" do
      assert {:ok, :close_polite} =
               Intent.classify_message("stop wasting my time", "en", nil)

      assert {:ok, :close_polite} =
               Intent.classify_message("Stop wasting my time", "en", nil)
    end

    test "keeps time-waste phrasing as :close_polite even with stop present" do
      assert {:ok, :close_polite} =
               Intent.classify_message("please stop wasting my time", "en", nil)
    end
  end
end
