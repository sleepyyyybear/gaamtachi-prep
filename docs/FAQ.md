# Gaâmtachi FAQ

## What is Gaâmtachi?

Gaâmtachi is a free, non-profit mobile app that supports PrEP adherence through a virtual-pet companion.

## Is local AI Chat available in every build?

There is no build-time alpha switch. Pet Chat is offered only when the device meets the local inference hardware requirements and the app is not running on web. On eligible devices, setup begins only after the user chooses Gaâmtachi in the chat model picker and confirms the warning. See the [local AI setup guide](local_ai_alpha.md) for details.

## What happens if this device cannot run local Chat?

The chat model picker is hidden and Pet setup cannot start. The Chat tab remains in AI Advisor mode, subject to the Advisor's separate consent and network requirements; the separate FAQs tab remains available and does not initialize local models.

## Where can I find answers to health questions?

Use the in-app FAQ. Its bilingual answers are maintained in the [FAQ content source](../flutter/lib/content/faq_data.dart), rather than duplicated in this product document.

## How is the in-app FAQ maintained and displayed?

Entries are authored in English and Vietnamese with a review status. The app displays only entries marked as reviewed; clinical entries remain subject to clinician review and a native Vietnamese speaker check before they can reach users. Search uses the selected language's question and answer text plus entry keywords. Questions open to show their answers, and a search with no matches shows an empty state.

For implementation details, see [`FaqEntry`](../flutter/lib/content/faq_entry.dart), the [`kFaq` data](../flutter/lib/content/faq_data.dart), and [`FaqContent`](../flutter/lib/ui/screens/faq.dart). This document intentionally does not reproduce clinical answers.

## Is the AI Advisor the same as local Chat?

No. The AI Advisor and on-device Gaâmtachi Chat are separate modes. AI Advisor is the default chat mode and remains available when Pet Chat is unsupported; its separate consent and network requirements still apply. The model picker is only shown when Pet Chat can run.

## How are remote Advisor questions screened?

Online Advisor questions are sent to our gateway after on-device redaction, including potentially sensitive or crisis content. When cloud Decision 1 routing is enabled, the gateway also sends the redacted question to Google for classification; this may incur provider usage or cost and must be covered by the Advisor consent disclosure. Greetings, casual chat, abusive or prompt-attack messages receive fixed responses; app-help questions open the existing FAQ; suicidal-intent messages open Help; only medical questions enter answer generation. With cloud routing disabled, the backend's deterministic urgent-question check runs before answer generation. Request throttles still apply to every route.