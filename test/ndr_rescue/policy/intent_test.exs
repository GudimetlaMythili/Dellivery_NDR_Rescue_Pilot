defmodule NdrRescue.Policy.IntentTest do
  use ExUnit.Case, async: true

  alias NdrRescue.Policy.Intent

  describe "classify_message/3 STOP opt-out" do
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

  describe "classify_message/3 close_polite boundary" do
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

  describe "classify_message/3 fallback" do
    test "returns :unclear for unrelated or empty input" do
      assert {:ok, :unclear} = Intent.classify_message("", "en", nil)
      assert {:ok, :unclear} = Intent.classify_message("hello", "en", nil)
      assert {:ok, :unclear} = Intent.classify_message(nil, "en", nil)
    end
  end
end
