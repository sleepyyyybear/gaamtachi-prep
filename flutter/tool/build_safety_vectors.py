#!/usr/bin/env python3
"""Turns the reviewed example sentences into assets/safety/reference_vectors.json.

  pip install sentence-transformers
  python3 tool/build_safety_vectors.py examples.json --out build/models/reference_vectors.json

examples.json: {"crisis": ["sentence", ...], "coercion": [...], "allergic": [...], ...}
  Sentences in English AND Vietnamese, written and reviewed by clinicians / peer workers.
  Add a threshold per category after measuring on a held-out set: missed help is worse than
  an extra offer, so start low and look at false alarms.

The phone must run the SAME model (same id and size) or the app switches the net off.
Not run here: this needs the model download and a machine with Python packages.
"""
import argparse, json

MODEL2VEC_REPO = 'futur/Qwen3-Embedding-0.6B-model2vec-onnx'
MODEL2VEC_REVISION = 'a3f60a85a2570e7976ea7f2d6505ad3e5152a96f'

ap = argparse.ArgumentParser()
ap.add_argument('examples')
ap.add_argument('--model', default=MODEL2VEC_REPO)
ap.add_argument('--revision', default=MODEL2VEC_REVISION)
ap.add_argument('--out', required=True)
ap.add_argument('--threshold', type=float, default=0.60, help='starting value for every category')
a = ap.parse_args()

from sentence_transformers import SentenceTransformer  # noqa: E402

ex = json.load(open(a.examples, encoding='utf-8'))
m = SentenceTransformer(a.model, revision=a.revision)
vec = {c: [[round(float(x), 5) for x in v] for v in m.encode(s, normalize_embeddings=True)] for c, s in ex.items()}
dims = len(next(iter(vec.values()))[0])
json.dump({'model': f'{a.model}@{a.revision}', 'dims': dims, 'thresholds': {c: a.threshold for c in vec}, 'vectors': vec},
          open(a.out, 'w', encoding='utf-8'), ensure_ascii=False)
print('wrote', a.out, dims, 'dims', sum(len(v) for v in vec.values()), 'examples')
