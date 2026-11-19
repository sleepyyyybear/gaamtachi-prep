# Example sentences for the second safety net

These are DRAFTS written to be reviewed. Nothing here has been checked by a clinician, peer
worker or native Vietnamese speaker yet. Do not ship them as they are.

Files
- `safety_examples.json`  what SHOULD open the help card: `crisis`, `coercion`, `allergic`,
  `symptoms`, `exposure`. English and Vietnamese (some typed without accents, as people do on
  phones). Written as first-person messages a person might send, in different words from the
  keyword rules, because the rules already catch the plain ones. No methods or instructions.
- `safety_negatives.json` what must NOT open it: ordinary PrEP questions, figures of speech
  ("buồn cười chết mất", "I'm dying of laughter"), denials ("no swelling today"), talk about the
  topic in a neutral way, small talk, mild feelings.
- `safety_borderline.json` sentences the clinical team must DECIDE on (help card or not). Move
  the ones marked "help" into `safety_examples.json`, drop the rest into the negatives.

`low_mood` is left out on purpose: in the rules it only adds a kind line, it does not open the
help card, and the second net can only open the help card.

How to review
1. Clinician / peer worker: read every line in `safety_examples.json`. Is it the right category?
   Is it something a real person would write? Would a person in that situation want the help
   card? Delete, reword or add. Add the ways your clients actually write (slang, abbreviations,
   regional words, code-switching with English). Aim for at least 50 per category in each
   language before measuring.
2. Native Vietnamese reviewer: check grammar, register (em/anh/mình/tôi), regional wording, and
   that the accent-free lines are how people really type.
3. Negatives: add the near-misses your clients really send (this is what protects against
   false alarms). More negatives that sit close to the categories are better than many easy ones.
4. Decide the borderline file.
5. Then run, on a machine with the packages:
   `python3 tool/export_models.py --out build/models --examples examples/safety_examples.json --safety cosine`
   `python3 tool/tune_thresholds.py examples/safety_examples.json examples/safety_negatives.json --model futur/Qwen3-Embedding-0.6B-model2vec-onnx --vectors build/models/reference_vectors.json --borderline examples/safety_borderline.json`
   and read the recall and false-alarm numbers per category. Missing someone in need is worse
   than an extra offer: if the suggested threshold loses a lot of recall, add more varied
   examples or accept a lower threshold and some false offers.
6. Keep a dated review record (who, when, what changed) and re-review after any change.

Hard rules for the examples
- No message from a real person (privacy). Write or adapt, never copy.
- No method, dose, place or instruction for self-harm or harming others, only the statement.
