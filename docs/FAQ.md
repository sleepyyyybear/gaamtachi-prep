# Gaâmtachi FAQ

## What is Gaâmtachi?

Gaâmtachi is a free, non-profit mobile app that supports PrEP adherence through a virtual-pet companion.

## Is local AI Chat available in every build?

No. On-device local Chat is an alpha feature, disabled by default and in normal/public builds. It is available only in explicitly opted-in alpha builds and on devices with an eligible inference backend. Enabling the alpha flag alone does not make unsupported hardware eligible. See the [local AI alpha guide](local_ai_alpha.md) for evaluation details.

## What do I see when local Chat is off or unavailable?

The existing Chat feature slot shows FAQs instead. They are displayed inside the Chat screen; the app does not start local-chat model setup or automatically switch to a cloud conversation.

## Where can I find answers to health questions?

Use the in-app FAQ. Its bilingual answers are maintained in the [FAQ content source](../flutter/lib/content/faq_data.dart), rather than duplicated in this product document.

## How is the in-app FAQ maintained and displayed?

Entries are authored in English and Vietnamese with a review status. The app displays only entries marked as reviewed; clinical entries remain subject to clinician review and a native Vietnamese speaker check before they can reach users. Search uses the selected language's question and answer text plus entry keywords. Questions open to show their answers, and a search with no matches shows an empty state.

For implementation details, see [`FaqEntry`](../flutter/lib/content/faq_entry.dart), the [`kFaq` data](../flutter/lib/content/faq_data.dart), and [`FaqContent`](../flutter/lib/ui/screens/faq.dart). This document intentionally does not reproduce clinical answers.

## Is the AI Advisor the same as local Chat?

No. The AI Advisor is a separate, optional feature with its own opt-in. Turning local Chat off does not automatically start an Advisor conversation.