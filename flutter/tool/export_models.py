#!/usr/bin/env python3
"""Makes the model files the app loads (see lib/models/model_loader.dart) and prints their hashes.

  pip install optimum[onnxruntime] onnxruntime sentence-transformers transformers huggingface_hub
  python3 tool/export_models.py --out build/models --examples examples.json --samples messages.txt

Steps (each can be skipped with --skip-...):
  1. BGE-M3 -> ONNX (feature extraction), int8 dynamic quantisation, tokenizer.json copied.
  2. reference_vectors.json from the reviewed example sentences, with the SAME model
     (tool/build_safety_vectors.py does the vectors; this calls it).
  4. Compares the app's tokenizer (a Python port of the Dart one in lib/models/unigram_tokenizer.dart)
     with the Hugging Face tokenizer on --samples (one message per line). Mismatches are listed:
     if many are real messages, the Dart tokenizer needs the model's normalisation table.
  5. Default --safety laya (BGE-M3 is skipped unless --safety cosine): downloads the Laya multilingual LiteRT model + tokenizer + calibration from
     litert-community/laya-LiteRT and copies examples/laya_safety.json next to them.
  6. Writes manifest.json (which model does what, plus the SHA-256 of every file) and prints the
     SHA-256 of the manifest: paste it into kManifestSha256 in lib/models/model_loader.dart.
     To try another model, change --safety (laya | cosine | none) and rebuild the manifest.

NOT run in the session that wrote it (needs downloads and a machine with the packages).
"""
import argparse, hashlib, json, os, shutil, subprocess, sys

ap = argparse.ArgumentParser()
ap.add_argument('--out', required=True)
ap.add_argument('--examples')
ap.add_argument('--samples')
ap.add_argument('--bge', default='BAAI/bge-m3')
ap.add_argument('--skip-bge', action='store_true', help='implied unless --safety cosine')
ap.add_argument('--safety', choices=['laya', 'cosine', 'none'], default='laya',
                help='which semantic safety net the manifest turns on')
ap.add_argument('--no-laya-download', dest='laya', action='store_false', help='do not fetch the Laya files (needs huggingface_hub otherwise)')
ap.add_argument('--laya-repo', default='litert-community/laya-LiteRT')
ap.add_argument('--laya-model', default='laya_ml_s256_wfp16.tflite')
ap.add_argument('--laya-config', default='examples/laya_safety.json')
a = ap.parse_args()
if a.safety != 'cosine':
    a.skip_bge = True  # BGE-M3 is only needed for the cosine net
os.makedirs(a.out, exist_ok=True)


def sha(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for c in iter(lambda: f.read(1 << 20), b''):
            h.update(c)
    return h.hexdigest()


def quantise(src, dst):
    from onnxruntime.quantization import quantize_dynamic, QuantType
    quantize_dynamic(src, dst, weight_type=QuantType.QInt8)


def port_encode_word(vocab, unk, word):
    """Python port of UnigramTokenizer.encodeWord, for the comparison in step 4."""
    text = '▁' + '▁'.join(word.split())
    n = len(text)
    max_len = max(len(p) for p in vocab)
    min_score = min(s for _, s in vocab.values())
    best = [float('-inf')] * (n + 1)
    frm = [-1] * (n + 1)
    pid = [-1] * (n + 1)
    best[0] = 0
    for i in range(n):
        if best[i] == float('-inf'):
            continue
        found = False
        for j in range(i + 1, min(n, i + max_len) + 1):
            piece = text[i:j]
            if piece in vocab:
                found = True
                idx, sc = vocab[piece]
                if best[i] + sc > best[j]:
                    best[j], frm[j], pid[j] = best[i] + sc, i, idx
        if not found and best[i] + min_score - 10 > best[i + 1]:
            best[i + 1], frm[i + 1], pid[i + 1] = best[i] + min_score - 10, i, unk
    out, at = [], n
    while at > 0:
        out.append(pid[at])
        at = frm[at]
    return out[::-1]


def compare_tokenizers(tok_json, hf_name, samples):
    from transformers import AutoTokenizer
    t = json.load(open(tok_json, encoding='utf-8'))
    vocab = {}
    for i, (p, s) in enumerate(t['model']['vocab']):
        vocab.setdefault(p, (i, s))
    unk = t['model'].get('unk_id', 0)
    hf = AutoTokenizer.from_pretrained(hf_name)
    bad = 0
    lines = [l.strip() for l in open(samples, encoding='utf-8') if l.strip()]
    for line in lines:
        mine = [i for w in line.split() for i in port_encode_word(vocab, unk, w)]
        ref = hf(line, add_special_tokens=False)['input_ids']
        if mine != ref:
            bad += 1
            if bad <= 10:
                print('  differs:', line[:70])
    print(f'  tokenizer check {hf_name}: {bad} of {len(lines)} messages differ')


files = []
if not a.skip_bge:
    raw = os.path.join(a.out, 'bge_raw')
    subprocess.check_call(['optimum-cli', 'export', 'onnx', '--model', a.bge, '--task', 'feature-extraction', raw])
    quantise(os.path.join(raw, 'model.onnx'), os.path.join(a.out, 'bge_m3.onnx'))
    shutil.copy(os.path.join(raw, 'tokenizer.json'), os.path.join(a.out, 'bge_m3_tokenizer.json'))
    files += ['bge_m3.onnx', 'bge_m3_tokenizer.json']
    if a.examples:
        subprocess.check_call([sys.executable, os.path.join(os.path.dirname(__file__), 'build_safety_vectors.py'),
                               a.examples, '--model', a.bge, '--out', os.path.join(a.out, 'reference_vectors.json')])
        files.append('reference_vectors.json')
    if a.samples:
        compare_tokenizers(os.path.join(a.out, 'bge_m3_tokenizer.json'), a.bge, a.samples)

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
                              'files': {'model': 'bge_m3.onnx', 'tokenizer': 'bge_m3_tokenizer.json',
                                        'vectors': 'reference_vectors.json'}}
used = {f for part in manifest.values() for f in part['files'].values()}
manifest['sha256'] = {f: sha(os.path.join(a.out, f)) for f in sorted(used)}
mpath = os.path.join(a.out, 'manifest.json')
with open(mpath, 'w', encoding='utf-8') as f:
    json.dump(manifest, f, indent=1)

print('\nmanifest.json written. Put this in lib/models/model_loader.dart:')
print(f"const String? kManifestSha256 = '{sha(mpath)}';")
