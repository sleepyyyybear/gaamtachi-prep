#!/usr/bin/env python3
"""Makes the model files the app loads (see lib/models/model_loader.dart) and prints their hashes.

  pip install sentence-transformers huggingface_hub
  python3 tool/export_models.py --out build/models --examples examples/safety_examples.json --safety cosine

Steps:
  1. Fetches the pinned Qwen3 Model2Vec ONNX model and tokenizer.
  2. reference_vectors.json from the reviewed example sentences, with the SAME model
     (tool/build_safety_vectors.py does the vectors; this calls it).
  3. Default --safety laya (Model2Vec is skipped unless --safety cosine): downloads the Laya multilingual LiteRT model + tokenizer + calibration from
     litert-community/laya-LiteRT and copies examples/laya_safety.json next to them.
  4. Writes manifest.json (which model does what, plus the SHA-256 of every file) and prints the
     SHA-256 of the manifest: paste it into kManifestSha256 in lib/models/model_loader.dart.
     To try another model, change --safety (laya | cosine | none) and rebuild the manifest.

NOT run in the session that wrote it (needs downloads and a machine with the packages).
"""
import argparse, hashlib, json, os, shutil, subprocess, sys

MODEL2VEC_REPO = 'futur/Qwen3-Embedding-0.6B-model2vec-onnx'
MODEL2VEC_REVISION = 'a3f60a85a2570e7976ea7f2d6505ad3e5152a96f'

ap = argparse.ArgumentParser()
ap.add_argument('--out', required=True)
ap.add_argument('--examples')
ap.add_argument('--skip-embedding', action='store_true', help='implied unless --safety cosine')
ap.add_argument('--safety', choices=['laya', 'cosine', 'none'], default='laya',
                help='which semantic safety net the manifest turns on')
ap.add_argument('--no-laya-download', dest='laya', action='store_false', help='do not fetch the Laya files (needs huggingface_hub otherwise)')
ap.add_argument('--laya-repo', default='litert-community/laya-LiteRT')
ap.add_argument('--laya-model', default='laya_ml_s256_wfp16.tflite')
ap.add_argument('--laya-config', default='examples/laya_safety.json')
a = ap.parse_args()
if a.safety == 'cosine' and a.skip_embedding:
    ap.error('--skip-embedding cannot be used with --safety cosine')
if a.safety == 'cosine' and not a.examples:
    ap.error('--examples is required with --safety cosine')
if a.safety != 'cosine':
    a.skip_embedding = True
os.makedirs(a.out, exist_ok=True)


def sha(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for c in iter(lambda: f.read(1 << 20), b''):
            h.update(c)
    return h.hexdigest()


files = []
if not a.skip_embedding:
    from huggingface_hub import hf_hub_download
    for remote, local in [('onnx/model.onnx', 'qwen3_model2vec.onnx'),
                          ('tokenizer.json', 'qwen3_model2vec_tokenizer.json')]:
        shutil.copy(hf_hub_download(MODEL2VEC_REPO, remote, revision=MODEL2VEC_REVISION),
                    os.path.join(a.out, local))
        files.append(local)
    if a.examples:
        subprocess.check_call([sys.executable, os.path.join(os.path.dirname(__file__), 'build_safety_vectors.py'),
                               a.examples, '--model', MODEL2VEC_REPO, '--revision', MODEL2VEC_REVISION,
                               '--out', os.path.join(a.out, 'reference_vectors.json')])
        files.append('reference_vectors.json')

if a.laya:
    from huggingface_hub import hf_hub_download
    for remote, local in [(a.laya_model, 'laya.tflite'), ('multilingual/tokenizer.json', 'laya_tokenizer.json')]:
        shutil.copy(hf_hub_download(a.laya_repo, remote), os.path.join(a.out, local))
        files.append(local)
    shutil.copy(a.laya_config, os.path.join(a.out, 'laya_safety.json'))
    files.append('laya_safety.json')

manifest = {}
if a.safety == 'laya':
    manifest['safety_net'] = {'kind': 'laya', 'runtime': 'tflite',
                              'files': {'model': 'laya.tflite', 'tokenizer': 'laya_tokenizer.json',
                                        'config': 'laya_safety.json'},
                              # the window is 256 tokens; check these against the model you ship
                              'output_shapes': {'token_logits': [1, 256], 'pooled_cls': [1, 768]}}
elif a.safety == 'cosine':
    manifest['safety_net'] = {'kind': 'cosine', 'runtime': 'onnx',
                              'files': {'model': 'qwen3_model2vec.onnx',
                                        'tokenizer': 'qwen3_model2vec_tokenizer.json',
                                        'vectors': 'reference_vectors.json'}}
used = {f for part in manifest.values() for f in part['files'].values()}
manifest['sha256'] = {f: sha(os.path.join(a.out, f)) for f in sorted(used)}
mpath = os.path.join(a.out, 'manifest.json')
with open(mpath, 'w', encoding='utf-8') as f:
    json.dump(manifest, f, indent=1)

print('\nmanifest.json written. Put this in lib/models/model_loader.dart:')
print(f"const String? kManifestSha256 = '{sha(mpath)}';")
