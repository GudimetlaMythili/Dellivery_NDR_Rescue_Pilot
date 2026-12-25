defmodule NdrRescue.Conversations.Templates do
  @moduledoc """
  Deterministic chat templates in English, Hindi, Hinglish and Tamil, plus a
  bilingual (Hindi + English) fallback when the customer's language is unknown.

  Slot windows follow the pilot rules: morning 9:00-12:00, afternoon
  12:00-17:00, evening 17:00-21:00 IST. Templates never promise refunds,
  discounts, free delivery, guarantees or unconfirmed bookings; every rendered
  string is passed through `NdrRescue.Policy.guard_reply/1` by the engine and a
  neutral fallback is used if that ever fails.
  """

  @languages [:en, :hi, :hinglish, :ta]

  @doc "Supported language atoms."
  @spec languages() :: [atom()]
  def languages, do: @languages

  @doc """
  Renders `key` for `language` (any of `@languages` or `:bilingual`).
  Interpolates only non-PII placeholders from `assigns` (`:date`, `:slot`,
  `:pincode`).
  """
  @spec render(atom(), atom(), map()) :: String.t()
  def render(:bilingual, key, assigns),
    do: render(:hi, key, assigns) <> "\n" <> render(:en, key, assigns)

  def render(lang, key, assigns) when lang in @languages do
    body = text(lang, key, assigns)

    case NdrRescue.Policy.guard_reply(body) do
      :ok -> body
      {:error, :forbidden_promise} -> neutral_fallback(lang)
    end
  end

  def render(_lang, _key, _assigns), do: neutral_fallback(:en)

  defp text(lang, key, assigns) do
    case {lang, key} do
      {:en, :opening} ->
        "Your delivery attempt failed. Reply with a new slot (morning 9-12, afternoon 12-5, evening 5-9), a corrected address, or prepaid instead of cash."

      {:hi, :opening} ->
        "आपका ऑर्डर डिलीवर नहीं हो सका. कृपया नया समय (सुबह 9-12, दोपहर 12-5, शाम 5-9), सही पता, या प्रीपेड चुनकर बताइए."

      {:hinglish, :opening} ->
        "Aapka order deliver nahi ho paya. Naya slot (subah 9-12, dopahar 12-5, shaam 5-9), sahi address, ya prepaid choose karke batayein."

      {:ta, :opening} ->
        "உங்கள் டெலிவரி முயற்சி தோல்வியானது. புதிய நேரம் (காலை 9-12, மதியம் 12-5, மாலை 5-9), சரியான முகவரி, அல்லது முன்பணம் தெரிவிக்கவும்."

      {:en, :ask_slot} ->
        "Please pick a date within today to the next 3 days (no Sundays) and a window: morning 9-12, afternoon 12-5, evening 5-9."

      {:hi, :ask_slot} ->
        "कृपया आज से अगले 3 दिनों में (रविवार नहीं) तारीख और समय चुनें: सुबह 9-12, दोपहर 12-5, शाम 5-9."

      {:hinglish, :ask_slot} ->
        "Aaj se agle 3 din (Sunday nahi) me se date aur window chunein: subah 9-12, dopahar 12-5, shaam 5-9."

      {:ta, :ask_slot} ->
        "இன்று முதல் அடுத்த 3 நாட்களில் (ஞாயிறு தவிர) தேதி மற்றும் நேரம் தேர்வு செய்யவும்: காலை 9-12, மதியம் 12-5, மாலை 5-9."

      {:en, :ask_pincode} ->
        "Please share your 6-digit pincode first; we will confirm the serviceable area before the rest of the address."

      {:hi, :ask_pincode} ->
        "कृपया पहले अपना 6 अंकों का पिनकोड बताइए; हम पहले सेवा क्षेत्र की पुष्टि करेंगे."

      {:hinglish, :ask_pincode} ->
        "Pehle apna 6 digit pincode batayein; hum pehle service area confirm karenge."

      {:ta, :ask_pincode} ->
        "முதலில் உங்கள் 6 இலக்க அஞ்சல் குறியீட்டைத் தெரிவிக்கவும்; பின்னர் முகவரி விவரங்கள்."

      {:en, :redirect_pincode} ->
        "That pincode is outside our service area. Please share a serviceable pincode so we can update the address."

      {:hi, :redirect_pincode} ->
        "यह पिनकोड सेवा क्षेत्र में नहीं है. कृपया सेवा क्षेत्र वाला पिनकोड बताइए ताकि पता अपडेट कर सकें."

      {:hinglish, :redirect_pincode} ->
        "Yeh pincode service area me nahi hai. Service area wala pincode batayein taaki address update kar sakein."

      {:ta, :redirect_pincode} ->
        "இந்த அஞ்சல் குறியீடு சேவை பகுதியில் இல்லை. சேவை பகுதியில் உள்ள குறியீட்டைத் தெரிவிக்கவும்."

      {:en, :ask_address} ->
        "Thanks. Please share house or flat details and a landmark along with the pincode."

      {:hi, :ask_address} ->
        "धन्यवाद. कृपया मकान/फ्लैट विवरण और लैंडमार्क पिनकोड के साथ बताइए."

      {:hinglish, :ask_address} ->
        "Thanks. Ghar/flat details aur landmark pincode ke saath batayein."

      {:ta, :ask_address} ->
        "நன்றி. வீடு/பிளாட் விவரங்கள் மற்றும் அடையாள இடத்தை குறியீட்டுடன் தெரிவிக்கவும்."

      {:en, :confirm} ->
        "Please confirm: #{assigns[:summary]}. Reply yes to confirm or no to change."

      {:hi, :confirm} ->
        "कृपया पुष्टि करें: #{assigns[:summary]}. हाँ कहें तो पुष्टि होगी, नहीं कहें तो बदलेंगे."

      {:hinglish, :confirm} ->
        "Confirm karein: #{assigns[:summary]}. Haan bolein to confirm ho jayega, nahi to badal denge."

      {:ta, :confirm} ->
        "உறுதிப்படுத்தவும்: #{assigns[:summary]}. ஆம் எனில் உறுதி, இல்லை எனில் மாற்றலாம்."

      {:en, :reminder} ->
        "We are waiting to arrange your delivery. Reply with a slot, corrected address, prepaid choice, or STOP to end messages."

      {:hi, :reminder} ->
        "हम आपकी डिलीवरी की व्यवस्था के लिए प्रतीक्षा कर रहे हैं. कृपया समय, सही पता, प्रीपेड या STOP भेजें."

      {:hinglish, :reminder} ->
        "Hum aapki delivery ke liye wait kar rahe hain. Slot, sahi address, prepaid ya STOP bhejein."

      {:ta, :reminder} ->
        "உங்கள் டெலிவரிக்காக காத்திருக்கிறோம். நேரம், சரியான முகவரி, முன்பணம் அல்லது STOP அனுப்பவும்."

      {:en, :refuse_promise} ->
        "We cannot make payment adjustments or waive delivery charges. We can help with a new delivery slot, a corrected address, or prepaid payment."

      {:hi, :refuse_promise} ->
        "हम कोई भुगतान समायोजन या शुल्क माफी नहीं कर सकते. हम नया डिलीवरी समय, सही पता या प्रीपेड में मदद कर सकते हैं."

      {:hinglish, :refuse_promise} ->
        "Hum koi payment adjustment ya charge waiver nahi kar sakte. Naya slot, sahi address ya prepaid me help kar sakte hain."

      {:ta, :refuse_promise} ->
        "கட்டணச் சலுகைகள் வழங்க முடியாது. புதிய நேரம், சரியான முகவரி அல்லது முன்பணத்தில் உதவலாம்."

      {:en, :close_polite} ->
        "Understood, we will close this conversation here. No further messages unless you write to us again."

      {:hi, :close_polite} ->
        "समझ गए, हम यह बातचीत यहीं समाप्त करते हैं. आप फिर लिखें तभी आगे संदेश भेजेंगे."

      {:hinglish, :close_polite} ->
        "Samajh gaye, hum ye baat yahin band kar dete hain. Aap phir likhein tabhi message bhejenge."

      {:ta, :close_polite} ->
        "புரிந்தது, இந்த உரையாடலை இங்கே நிறுத்துகிறோம். நீங்கள் மீண்டும் எழுதினால் மட்டும் செய்தி அனுப்புவோம்."

      {:en, :opt_out_ack} ->
        "You have been unsubscribed. We will not message you again."

      {:hi, :opt_out_ack} ->
        "आपकी सदस्यता समाप्त कर दी गई है. हम फिर संदेश नहीं भेजेंगे."

      {:hinglish, :opt_out_ack} ->
        "Aapki subscription band kar di gayi hai. Hum fir message nahi bhejenge."

      {:ta, :opt_out_ack} ->
        "உங்கள் சந்தா நிறுத்தப்பட்டது. மீண்டும் செய்தி அனுப்ப மாட்டோம்."

      {:en, :write_ack} ->
        "Recorded. We will share the confirmed detail once the update is processed."

      {:hi, :write_ack} ->
        "दर्ज कर लिया गया. अपडेट पूरा होने पर पुष्टि साझा करेंगे."

      {:hinglish, :write_ack} ->
        "Record ho gaya. Update hone par confirmation share karenge."

      {:ta, :write_ack} ->
        "பதிவு செய்யப்பட்டது. முடிந்ததும் உறுதி விவரம் பகிரப்படும்."

      {:en, :unclear} ->
        "Could you reply with a delivery date and window, a corrected address, prepaid, or STOP?"

      {:hi, :unclear} ->
        "कृपया तारीख और समय, सही पता, प्रीपेड या STOP लिखकर उत्तर दें."

      {:hinglish, :unclear} ->
        "Date aur window, sahi address, prepaid ya STOP likhkar jawab dein."

      {:ta, :unclear} ->
        "தேதி மற்றும் நேரம், சரியான முகவரி, முன்பணம் அல்லது STOP என பதில் அனுப்பவும்."

      {:_, _} ->
        neutral_fallback(:en)
    end
  end

  defp neutral_fallback(:hi), do: "कृपया तारीख/समय, पता या प्रीपेड चुनकर बताइए."
  defp neutral_fallback(:ta), do: "தேதி/நேரம், முகவரி அல்லது முன்பணம் தெரிவிக்கவும்."
  defp neutral_fallback(:hinglish), do: "Date/window, address ya prepaid batayein."
  defp neutral_fallback(_), do: "Please pick a date and window, an address, or prepaid."
end
