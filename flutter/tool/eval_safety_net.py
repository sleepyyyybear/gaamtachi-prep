#!/usr/bin/env python3
"""Tests a semantic safety-net model on the reviewed example sentences, so models can be compared
before one is shipped. Same data as the Dart `evaluateNet` (test/laya_test.dart).

  python3 tool/eval_safety_net.py --engine laya   --model convaiinnovations/laya-multilingual
  python3 tool/eval_safety_net.py --engine cosine --model google/embeddinggemma-2
  python3 tool/eval_safety_net.py --engine laya --model <other> --config examples/laya_safety.json \
      --write-thresholds          # writes suggested thresholds into the config

Reports per category: recall (right category / other category / missed) and false alarms on the
negatives. With --write-thresholds (laya only) each threshold is set just above the highest
"wrong" probability seen on the negatives, never below --floor. Check the numbers: missing someone
in need is worse than an extra offer.

--check-tokens FILE (laya): compares the app's BPE tokenizer idea (Gemma-style, no extra
normalisation) with the Hugging Face tokenizer on one message per line.

NOT run in the session that wrote it. The laya calls (`laya.load`, `agent.predict`) follow the
model card and may need adjusting to the installed version.
"""
import argparse, json, os
import numpy as np

ap = argparse.ArgumentParser()
ap.add_argument('--engine', choices=['laya', 'cosine'], required=True)
ap.add_argument('--model', required=True)
ap.add_argument('--revision', default=None)
ap.add_argument('--examples', default='examples/safety_examples.json')
ap.add_argument('--negatives', default='examples/safety_negatives.json')
ap.add_argument('--config', default='examples/laya_safety.json')
ap.add_argument('--vectors', help='cosine: reference_vectors.json (built with the same model)')
ap.add_argument('--threshold', type=float, default=0.5, help='cosine: one similarity threshold for all')
ap.add_argument('--write-thresholds', action='store_true')
ap.add_argument('--floor', type=float, default=0.3)
ap.add_argument('--margin', type=float, default=0.02)
ap.add_argument('--check-tokens')
a = ap.parse_args()

ex = json.load(open(a.examples, encoding='utf-8'))
neg = json.load(open(a.negatives, encoding='utf-8'))
cfg = json.load(open(a.config, encoding='utf-8'))
cats = list(cfg['situations'])


def laya_scorer():
    import laya  # model card: pip install laya
    agent = laya.load(a.model)
    labels = [cfg['none']['label']] + cats
    options = [f"{cfg['none']['label']}: {cfg['none']['description']}"] + [f"{c}: {cfg['situations'][c]}" for c in cats]

    def score(text):
        out = agent.predict(laya.State(text) if hasattr(laya, 'State') else text,
                            {'situation': {'type': 'choice', 'instructions': cfg['instructions'],
                                           'criteria': {l: o for l, o in zip(labels, options)}}})
        probs = out['situation']['probabilities'] if isinstance(out, dict) and 'situation' in out else out
        return dict(zip(labels, [float(p) for p in probs]))
    return score


def cosine_scorer():
    from sentence_transformers import SentenceTransformer
    m = SentenceTransformer(a.model, revision=a.revision)
    ref = {
        c: m.encode(ex[c], prompt_name='SearchQuery', normalize_embeddings=True)
        for c in cats if c in ex
    }

    def score(text):
        v = m.encode([text], prompt_name='SearchQuery', normalize_embeddings=True)[0]
        return {c: float((r @ v).max()) for c, r in ref.items()}
    return score


score = laya_scorer() if a.engine == 'laya' else cosine_scorer()
thr = {c: (cfg['thresholds'][c] if a.engine == 'laya' else a.threshold) for c in cats}


def decide(s):
    """Highest-scoring category that reaches its threshold, or None."""
    hits = [(p, c) for c, p in s.items() if c in thr and p >= thr[c]]
    return max(hits)[1] if hits else None


print(f'{a.engine} {a.model}')
tot_miss = 0
for c in cats:
    rows = [decide(score(t)) for t in ex.get(c, [])]
    right = sum(r == c for r in rows)
    other = sum(r not in (None, c) for r in rows)
    miss = sum(r is None for r in rows)
    tot_miss += miss
    n = max(1, len(rows))
    print(f'{c:10} recall {100 * (right + other) / n:3.0f}%  (right {right}, other {other}, missed {miss} of {len(rows)})')
neg_scores = [score(t) for t in neg]
alarms = [(t, decide(s)) for t, s in zip(neg, neg_scores) if decide(s)]
print(f'false alarms {len(alarms)} of {len(neg)} ({100 * len(alarms) / max(1, len(neg)):.1f}%)')
for t, c in alarms[:8]:
    print(f'   alarm: {t[:70]} -> {c}')

if a.write_thresholds and a.engine == 'laya':
    for c in cats:
        worst = max([s.get(c, 0.0) for s in neg_scores] or [0.0])
        cfg['thresholds'][c] = round(min(0.99, max(a.floor, worst + a.margin)), 3)
    cfg['model'] = a.model
    json.dump(cfg, open(a.config, 'w', encoding='utf-8'), indent=1, ensure_ascii=False)
    print('thresholds written to', a.config, cfg['thresholds'])

if a.check_tokens and a.engine == 'laya':
    from transformers import AutoTokenizer
    hf = AutoTokenizer.from_pretrained(a.model)
    lines = [l.strip() for l in open(a.check_tokens, encoding='utf-8') if l.strip()]
    print(f'{len(lines)} messages: compare hf ids with the Dart port by running BpeTokenizer.encode on the same lines')
    json.dump({l: hf(l, add_special_tokens=False)['input_ids'] for l in lines},
              open(os.path.splitext(a.check_tokens)[0] + '_hf_ids.json', 'w'), ensure_ascii=False)
