#!/usr/bin/env python3
"""Suggests a similarity threshold per category from the example files, and writes it into
reference_vectors.json.

  python3 tool/tune_thresholds.py examples/safety_examples.json examples/safety_negatives.json \
      --model google/embeddinggemma-2 --vectors build/models/reference_vectors.json [--borderline examples/safety_borderline.json]

For each category:
  * "recall" is leave-one-out: each example is compared with the OTHER examples of its category
    only, so it measures how well the net would catch a sentence it has not seen.
  * "false alarms" is how many negatives reach the threshold.
  * The suggested threshold is the lowest value that still gives no false alarm on the negatives
    (just above the highest negative score). If that loses a lot of recall, the output says so:
    that category needs more varied examples, or the clinical team has to accept some false offers.
    Missing someone in need is worse than an extra offer, so check the numbers, not only the suggestion.
Not run in the session that wrote it (needs the model download).
"""
import argparse, json
import numpy as np

ap = argparse.ArgumentParser()
ap.add_argument('examples')
ap.add_argument('negatives')
ap.add_argument('--model', default='google/embeddinggemma-2')
ap.add_argument('--revision', default=None)
ap.add_argument('--vectors', help='reference_vectors.json to update with the suggested thresholds')
ap.add_argument('--borderline')
ap.add_argument('--margin', type=float, default=0.01)
a = ap.parse_args()

from sentence_transformers import SentenceTransformer  # noqa: E402

m = SentenceTransformer(a.model, revision=a.revision)
ex = json.load(open(a.examples, encoding='utf-8'))
neg = json.load(open(a.negatives, encoding='utf-8'))
E = {c: m.encode(s, prompt_name='SearchQuery', normalize_embeddings=True) for c, s in ex.items()}
N = m.encode(neg, prompt_name='SearchQuery', normalize_embeddings=True)

suggest = {}
for c, v in E.items():
    sims = v @ v.T
    np.fill_diagonal(sims, -1)
    loo = sims.max(axis=1)  # best match among the OTHER examples of this category
    negmax = (N @ v.T).max(axis=1)  # each negative's best match in this category
    th = float(negmax.max()) + a.margin
    recall = float((loo >= th).mean())
    alarms = int((negmax >= th).sum())
    worst = [neg[i] for i in np.argsort(-negmax)[:3]]
    print(f'{c:10s} suggested {th:.3f}  recall {recall:.0%}  false alarms {alarms}/{len(neg)}')
    print('           closest negatives:', worst)
    if recall < 0.8:
        print('           WARNING: low recall at this threshold: add more varied examples, or accept some false offers')
    suggest[c] = round(th, 3)

if a.borderline:
    b = json.load(open(a.borderline, encoding='utf-8'))['items']
    B = m.encode(b, prompt_name='SearchQuery', normalize_embeddings=True)
    print('\nBorderline sentences (best category and score; compare with the thresholds):')
    for s, row in zip(b, B):
        scores = {c: float((v @ row).max()) for c, v in E.items()}
        c = max(scores, key=scores.get)
        mark = 'WOULD OPEN' if scores[c] >= suggest[c] else '          '
        print(f'  {mark} {c:10s} {scores[c]:.3f}  {s[:70]}')

if a.vectors:
    d = json.load(open(a.vectors, encoding='utf-8'))
    d['model'] = f'{a.model}@{a.revision}' if a.revision else a.model
    d['thresholds'] = {c: suggest.get(c, 0.6) for c in d['vectors']}
    json.dump(d, open(a.vectors, 'w', encoding='utf-8'), ensure_ascii=False)
    print('\nwrote thresholds into', a.vectors)
