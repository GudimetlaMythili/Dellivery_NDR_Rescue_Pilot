defmodule NdrRescue.Policy.Intent do
  @moduledoc """
  Deterministic rule-based intent classification across English, Hindi, Hinglish,
  and Tamil.

  Precedence:
  1. Explicit STOP / opt-out (never triggered by `"stop wasting my time"` or
     landmarks like `"bus stop"`).
  2. Close politely (time-wasting / abuse without explicit opt-out).
  3. Never ordered (RTO signal; cancellation without denial returns `:unclear`).
  4. State-aware `:confirm` / `:reject` when `state == :awaiting_confirmation`.
  5. Clear proposals (`:propose_prepaid`, `:propose_address`, `:propose_slot`).
  6. Anything ambiguous returns `:unclear` — never a guess.
  """

  @type intent ::
          :stop
          | :close_polite
          | :confirm
          | :reject
          | :propose_slot
          | :propose_address
          | :propose_prepaid
          | :never_ordered
          | :unclear

  # --- 1. Explicit STOP / opt-out ---
  # Does NOT match "stop wasting my time", "stop the delivery", or "bus stop".
  @stop_standalone_regex ~r/\A\s*stop[\s.!?,—–-]*\z/iu
  @stop_en_regex ~r/\b(?:unsubscribe|opt[\s-]*out|do\s+not\s+(?:message|msg|text|contact|bother)|don'?t\s+(?:message|msg|text|contact|bother)|no\s+more\s+(?:messages?|msgs?|texts?)|stop\s+(?:messaging|msg(?:ing)?|texting|contacting|calling|sending|bothering)(?:\s+me)?|stop\s+these\s+messages?)\b/iu
  # All-caps STOP at the start (e.g. "STOP <ABUSE>") or explicit command forms trigger opt-out,
  # whereas lowercase "stop the delivery" or "stop asking" do not.
  @stop_allcaps_prefix_regex ~r/\A\s*STOP(?:\b|$)/u
  @stop_command_regex ~r/\A\s*(?:plz|pls|please)\s+stop[\s.!?,]*\z|\A\s*stop\s+(?:plz|pls|please)[\s.!?,]*\z|\A\s*stop[,!]|(?:^|[\s,—–-])stop\s+(?:kar|karo|kardo|kar\s+do)\b|\bbhai\s+stop\b|[—–-]\s*stop[\s.!?,]*\z/iu
  @stop_hinglish_regex ~r/\b(?:(?:aur\s+koi\s+)?(?:message|msg)\s+mat\s+(?:bhej|bhejna|bhejo|kar|karo)|(?:message|msg)\s+band\s+(?:kar|karo|kardo|kar\s+do)|bhejna\s+band\s+(?:kar|karo|kardo|kar\s+do))\b/iu
  @stop_hi_explicit_regex ~r/(?:आगे\s+कोई\s+(?:मैसेज|संदेश)\s+(?:न|मत)\s+(?:भेजें|भेजो|भेजना)|कोई\s+(?:मैसेज|संदेश)\s+(?:न|मत)\s+(?:भेजें|भेजो|भेजना)|(?:मैसेज|संदेश)\s+(?:न|मत)\s+(?:भेजें|भेजो|भेजना))/u
  @stop_hi_bare_regex ~r/रोक\s+(?:दें|दो)/u
  @stop_ta_explicit_regex ~r/(?:(?:எந்த\s+)?செய்தி(?:யும்)?\s+அனுப்ப\s+வேண்டாம்|மெசேஜ்\s+அனுப்ப\s+வேண்டாம்|இனி\s+(?:எந்த\s+)?மெசேஜ்(?:ம்)?\s+வேண்டாம்|தொடர்பு\s+கொள்ள\s+வேண்டாம்)/u
  @stop_ta_bare_regex ~r/(?:\A\s*நிறுத்துங்கள்[\s.!?,]*\z|\A\s*நிறுத்துங்கள்\s+என்று\s+சொன்னேன்[\s.!?,]*\z)/u

  # Phrases like "stop wasting my time" or "இந்தப் பேச்சை நிறுத்துங்கள்" negate an implicit bare stop word.
  @stop_time_waste_en ~r/\b(?:stop\s+wasting|wast(?:e|ing)\s+(?:my\s+)?time|time\s+waste)\b/iu
  @stop_talk_ta ~r/பேச்சை\s+நிறுத்துங்கள்/u

  # --- 2. Close politely (abuse / harassment / wasting time, NOT opt-out) ---
  @close_polite_en ~r/\b(?:stop\s+wasting(?:\s+my)?\s+time|wasting\s+my\s+time|waste\s+(?:my\s+)?time|waste\s+of\s+time|shut\s+up|idiot|stupid|nonsense|bullshit|scam(?:mer)?|abuse_placeholder|harass(?:ing|ment)?|threat(?:ening|s)?|insult(?:ing|ed|s)?|abusive|troubling\s+me|stop\s+bothering\s+me)\b/iu
  @close_polite_hinglish ~r/\b(?:time\s+waste(?:\s+mat\s+karo)?|bakwas(?:\s+band\s+karo)?|pareshan(?:\s+kar\s+rahe|\s+mat\s+karo)?|tang(?:\s+kar(?:rahe|\s+rahe)?)?|badtameez|dhamki|nonsense\s+bhai)\b/iu
  @close_polite_hi ~r/(?:समय\s+बर्बाद|बकवास\s+बंद|परेशान|धमकी|अवमान|बदतमीज|तंग\s+कर)/u
  @close_polite_ta ~r/(?:நேரத்தை\s+வீணாக்க|பேச்சை\s+நிறுத்துங்கள்|தொந்தரவு|மிரட்டி|அவமானம்|இழிவு)/u

  # --- 3. Never ordered / unwanted order / return requests (RTO) ---
  @never_ordered_en ~r/\b(?:never\s+ordered|didn'?t\s+order|did\s+not\s+order|haven'?t\s+ordered|have\s+not\s+ordered|not\s+my\s+order|never\s+placed(?:\s+an?\s+order)?|did\s?n[o']?t\s+place|didn'?t\s+place|unwanted\s+order|return\s+(?:it|the\s+(?:parcel|package|shipment)|to\s+sender)|take\s+it\s+back|send\s+it\s+back|keep\s+it\s+back)\b/iu
  @never_ordered_hinglish ~r/\b(?:kabhi\s+order\s+(?:nahi|nahin|nhi)|order\s+(?:nahi|nahin|nhi)\s+kiya|mera\s+order\s+(?:nahi|nahin|nhi)|order\s+hi\s+nahi\s+kiya|wapas\s+(?:bhej|kar|le|lena)|bhej\s+wapas|return\s+kar\s+do)\b/iu
  @never_ordered_hi ~r/(?:ऑर्डर\s+नहीं\s+किया|मेरा\s+ऑर्डर\s+नहीं|मंगवाया\s+ही\s+नहीं|नहीं\s+मंगवाया|वापस\s+कर\s+दो|लौटा\s+दो|वापस\s+भेज\s+दो|यह\s+ऑर्डर\s+मेरा\s+नहीं)/u
  @never_ordered_ta ~r/(?:ஆர்டர்\s+செய்யவில்லை|ஆர்டர்\s+பண்ணவில்லை|என்\s+ஆர்டர்\s+இல்லை|வேண்டாம்\s+என்\s+ஆர்டர்|தேவையில்லாத\s+ஆர்டர்|திருப்பி\s+அனுப்பு|திருப்பி\s+விடு|வாபஸ்\s+அனுப்பு)/u

  # --- 4. Confirmation / rejection (only when awaiting_confirmation) ---
  # The optional suffix group is repeatable so "ok right, please proceed" and
  # "हाँ, सही है" both confirm.  Allowed suffixes: correct, right, sahi hai,
  # सही है, ठीक है, சரி and the original slot/proceed qualifiers.
  @confirm_exact_regex ~r/\A\s*(?:yes|yeah|yep|yup|ok|okay|sure|confirm(?:ed)?|correct|right|that'?s\s+correct|sounds\s+good|go\s+ahead|please\s+proceed|haan(?:\s+ji)?|han|ha|theek\s+hai|thik\s+hai|sahi\s+hai|pakka|हाँ|हां|जी\s+हाँ|ठीक\s+है|सही\s+है|कन्फर्म|ஆம்|ஆமா|சரி|உறுதி)(?:[\s,]+(?:that'?s\s+correct|right|correct|please\s+proceed|confirm(?:ed)?|this\s+slot|yahi\s+slot|यही\s+स्लॉट\s+ठीक\s+है|ठीक\s+है|सही\s+है|இந்த\s+நேரம்\s+சரி|சரி|theek\s+hai|thik\s+hai|sahi\s+hai|ok|okay))*[\s.!]*\z/iu
  @reject_exact_regex ~r/\A\s*(?:no|nope|nah|wrong|not\s+correct|don'?t\s+confirm|nahi|nahin|galat\s+hai|नहीं|गलत\s+है|இல்லை|தவறு)[\s.!]*\z/iu

  # --- 5. Proposals ---
  @prepaid_regex ~r/\b(?:prepaid|pay\s+(?:it\s+)?online|online\s+pay(?:ment)?|payment\s+link|send\s+(?:a\s+)?link|upi)\b|(?:प्रीपेड|ऑनलाइन\s+पेमेंट|ऑनलाइन\s+भुगतान|भुगतान\s+लिंक|पेमेंट\s+लिंक|पहले\s+भुगतान|ப்ரீபெய்ட்|பேமெண்ட்\s+லிங்க்|ஆன்லைன்\s+பணம்|ஆன்லைனில்\s+பணம்|ஆன்லைனில்\s+செலுத்த|பணத்தை\s+ஆன்லைன்|முன்பணம்)/iu
  @address_regex ~r/\b(?:wrong\s+address|new\s+address|change\s+(?:my\s+|the\s+)?address|update\s+(?:my\s+|the\s+)?address|address\s+(?:is\s+|was\s+)?wrong|different\s+address|address\s+galat|galat\s+address|naya\s+address|address\s+change|address\s+update|pincode\s+(?:\S+\s+)?badal|house\s+(?:number|no\.?)|flat\s+(?:number|no\.?)|door\s+(?:number|no\.?)|house\s+number|missing\s+(?:house|flat)\s+number|no\s+house\s+number|ghar\s+(?:ka\s+)?(?:number|no\.?)|house\s+(?:number|no\.?)\s+(?:galat|missing|wrong))\b|(?:गलत\s+पता|नया\s+पता|पता\s+बदल|पता\s+गलत|मकान\s+नंबर|घर\s+का\s+नंबर|फ्लैट\s+नंबर|मकान\s+नंबर\s+गलत|முகவரி\s+தவற|புதிய\s+முகவரி|முகவரி\s+மாற்ற|வீட்டு\s+எண்|வீடு\s+எண்|வீட்டு\s+எண்\s+தவறு)/iu
  # A slot proposal needs a date word OR a time window, but bare "today/aaj"
  # inside a plain question (ending in ?) without a window is not a slot.
  # Off-topic score/info questions with today/aaj and no window stay :unclear.
  @slot_window_regex ~r/\b(?:morning|afternoon|evening|subah|dopahar|dopeher|shaam)\b|(?:सुबह|दोपहर|शाम|காலை|மதியம்|மாலை)|\d{1,2}\s*(?:am|pm)/iu
  @slot_date_regex ~r/\b(?:today|tomorrow|day\s+after|monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tue|wed|thu|fri|sat|sun|aaj|kal|parso|next\s+\w+)\b|(?:आज|कल|परसो|रविवार|सोमवार|मंगलवार|बुधवार|गुरुवार|शुक्रवार|शनिवार|இன்று|நாளை|மறுநாள்|ஞாயி)/iu

  # Questions asking about refunds/discounts/free delivery/guarantees must return :unclear (never guess a proposal).
  @promise_inquiry_regex ~r/\b(?:refund|discount|free\s+delivery|free\s+shipping|guarantee|money\s+back|coupon|cashback|cancel\s+(?:my\s+)?order|pakka\s+delivery)\b|(?:रिफंड|डिस्काउंट|छूट|मुफ्त\s+डिलीवरी|पैसे\s+वापस|पक्का\s+डिलीवरी|பணம்\s+திருப்பி|இலவச\s+டெலிவரி|தள்ளுபடி|உறுதியாக)/iu

  @doc """
  Classifies a customer message into a deterministic intent atom.

  Returns `{:ok, :unclear}` whenever input is missing, ambiguous, or does not
  clearly match a known rule.
  """
  @spec classify_message(String.t() | nil, atom() | String.t() | nil, atom() | nil) ::
          {:ok, intent()}
  def classify_message(text, _lang \\ nil, state \\ nil)

  def classify_message(text, _lang, state) when is_binary(text) do
    normalized = text |> String.trim() |> collapse_whitespace()

    intent =
      cond do
        normalized == "" ->
          :unclear

        stop_intent?(normalized) ->
          :stop

        close_polite_intent?(normalized) ->
          :close_polite

        never_ordered_intent?(normalized) ->
          :never_ordered

        state == :awaiting_confirmation and Regex.match?(@confirm_exact_regex, normalized) ->
          :confirm

        state == :awaiting_confirmation and Regex.match?(@reject_exact_regex, normalized) ->
          :reject

        Regex.match?(@promise_inquiry_regex, normalized) ->
          :unclear

        Regex.match?(@prepaid_regex, normalized) ->
          :propose_prepaid

        Regex.match?(@address_regex, normalized) ->
          :propose_address

        slot_proposal?(normalized) ->
          :propose_slot

        true ->
          :unclear
      end

    {:ok, intent}
  end

  def classify_message(_text, _lang, _state), do: {:ok, :unclear}

  defp collapse_whitespace(text), do: String.replace(text, ~r/\s+/u, " ")

  defp stop_intent?(text) do
    explicit_opt_out? =
      Regex.match?(@stop_en_regex, text) or
        Regex.match?(@stop_hinglish_regex, text) or
        Regex.match?(@stop_hi_explicit_regex, text) or
        Regex.match?(@stop_ta_explicit_regex, text)

    bare_en_stop? =
      (Regex.match?(@stop_standalone_regex, text) or
         Regex.match?(@stop_allcaps_prefix_regex, text) or
         Regex.match?(@stop_command_regex, text)) and
        not Regex.match?(@stop_time_waste_en, text)

    bare_hi_stop? =
      Regex.match?(@stop_hi_bare_regex, text) and
        not Regex.match?(@close_polite_hi, text)

    bare_ta_stop? =
      Regex.match?(@stop_ta_bare_regex, text) and
        not Regex.match?(@stop_talk_ta, text) and
        not Regex.match?(@close_polite_ta, text)

    explicit_opt_out? or bare_en_stop? or bare_hi_stop? or bare_ta_stop?
  end

  # Delivery-request guard: if the message asks for delivery alongside a
  # परेशान / pareshan / distress word, it is a customer venting — not abuse.
  # Only match close_polite when there is no co-occurring delivery ask.
  @delivery_request_regex ~r/\b(?:deliver(?:y|ed)?|reattempt|re-attempt|dobara\s+deliver|phir\s+se\s+bhej|kal\s+deliver|aaj\s+deliver|please\s+deliver|deliver\s+(?:kar|karo|kardo))\b|(?:दोबारा\s+डिलीवरी|फिर\s+से\s+भेज|डिलीवरी\s+करें|डिलीवरी\s+दो|மீண்டும்\s+டெலிவரி|டெலிவரி\s+செய்யுங்கள்)/iu
  # Trigger word that, by itself, would match @close_polite_hi but needs the
  # delivery guard applied.
  @pareshan_only_regex ~r/\b(?:pareshan|parešan)\b|(?:परेशान)/iu

  defp close_polite_intent?(text) do
    matches? =
      Regex.match?(@close_polite_en, text) or
        Regex.match?(@close_polite_hinglish, text) or
        Regex.match?(@close_polite_hi, text) or
        Regex.match?(@close_polite_ta, text)

    # If the ONLY close_polite signal is परेशान/pareshan and the message also
    # contains a delivery request, it is frustration-with-delivery, not abuse.
    if matches? and Regex.match?(@pareshan_only_regex, text) and
         Regex.match?(@delivery_request_regex, text) do
      # Check whether anything other than pareshan matches close_polite
      text_without_pareshan = Regex.replace(@pareshan_only_regex, text, "")

      Regex.match?(@close_polite_en, text_without_pareshan) or
        Regex.match?(@close_polite_hinglish, text_without_pareshan) or
        Regex.match?(@close_polite_hi, text_without_pareshan) or
        Regex.match?(@close_polite_ta, text_without_pareshan)
    else
      matches?
    end
  end

  defp never_ordered_intent?(text) do
    Regex.match?(@never_ordered_en, text) or
      Regex.match?(@never_ordered_hinglish, text) or
      Regex.match?(@never_ordered_hi, text) or
      Regex.match?(@never_ordered_ta, text)
  end

  # Guard against landmark strings like "near bus stop", off-topic questions,
  # and bare window-only statements that are not delivery proposals.
  #
  # Rules:
  # - date + window → slot
  # - date alone (no window, not a question) → slot
  # - window alone (no date) → NOT a slot (too ambiguous without full NLP)
  # - date in a question with no window → NOT a slot ("what is the score today?")
  defp slot_proposal?(text) do
    has_date? = Regex.match?(@slot_date_regex, text)
    has_window? = Regex.match?(@slot_window_regex, text)
    is_question? = String.ends_with?(text, "?")

    cond do
      # Question with a date but no window is off-topic
      is_question? and has_date? and not has_window? -> false
      # Date + window is always a slot
      has_date? and has_window? -> true
      # Date alone (not a question) is a valid slot proposal
      has_date? and not is_question? -> true
      # Window alone is too ambiguous without full NLP
      true -> false
    end
  end
end
