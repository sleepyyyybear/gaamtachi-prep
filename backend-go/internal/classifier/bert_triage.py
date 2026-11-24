#!/usr/bin/env python3
"""
Dual-BERT Clinical Triage & Semantic Cleaner (Batched)
- Vietnamese: PhoBERT (vinai/phobert-base-v2)
- English: PubMedBERT (microsoft/BiomedNLP-BiomedBERT-base-uncased-abstract-fulltext)

Evaluates documents without an LLM:
1. Filters out non-medical / administrative / directory pages based on semantic embedding similarity.
2. Strips inline commercial boilerplate, appointment prompts, and author booking lines.
3. Preserves clinical knowledge for ingestion into Qdrant.
"""

import sys
import os
import glob
import re
import time
import warnings
warnings.filterwarnings("ignore")

import torch
import numpy as np
from transformers import AutoTokenizer, AutoModel

# Set optimal torch CPU threads
torch.set_num_threads(4)

# Reference semantic prototypes
CLINICAL_PROTOTYPES_VI = [
    "Chẩn đoán, điều trị, triệu chứng bệnh lý và phác đồ điều trị y khoa lâm sàng.",
    "Bệnh học, nguyên nhân gây bệnh, biến chứng nguy hiểm, hướng dẫn dùng thuốc và chăm sóc bệnh nhân.",
    "Chỉ số xét nghiệm máu, kháng thể kháng nguyên, phòng ngừa nhiễm trùng và tiêm chủng vắc xin.",
]

ADMIN_PROTOTYPES_VI = [
    "Danh sách người thực hành khám bệnh, chữa bệnh cấp giấy phép hành nghề chứng chỉ.",
    "Hoạt động công đoàn, đoàn thanh niên, hội thi, văn nghệ thể thao, tết trung thu và từ thiện.",
    "Báo cáo kết quả đánh giá chất lượng bệnh viện, thông báo tuyển dụng và đấu thầu.",
    "Đặt lịch khám ngay, tải ứng dụng di động theo dõi hồ sơ bệnh án, liên hệ hotline tư vấn.",
]

CLINICAL_PROTOTYPES_EN = [
    "Clinical diagnosis, symptoms, etiology, treatment protocols, and pathology of medical diseases.",
    "Pharmacotherapy, drug dosages, medical complications, patient management, and disease prevention.",
    "Biomedical laboratory test results, diagnostic biomarkers, immunology, and clinical trial outcomes.",
]

ADMIN_PROTOTYPES_EN = [
    "Terms of use of the website, privacy policy, legal disclaimers, and copyright notices.",
    "How the organization is funded, financial accountability, administrative governance, and constitution.",
    "Campaign posters, advocacy materials, public awareness slogans, and WhatsApp support links.",
    "Alphabetical organization directory, list of health topic links without clinical content.",
]

def find_model_path(repo_id):
    org_name = repo_id.replace("/", "--")
    cache_base = os.path.expanduser(f"~/.cache/huggingface/hub/models--{org_name}/snapshots")
    if os.path.isdir(cache_base):
        snapshots = sorted([os.path.join(cache_base, s) for s in os.listdir(cache_base) if os.path.isdir(os.path.join(cache_base, s))])
        for s in reversed(snapshots):
            if os.path.exists(os.path.join(s, "config.json")):
                return s
    return repo_id

def mean_pooling(model_output, attention_mask):
    token_embeddings = model_output[0]
    input_mask_expanded = attention_mask.unsqueeze(-1).expand(token_embeddings.size()).float()
    return torch.sum(token_embeddings * input_mask_expanded, 1) / torch.clamp(input_mask_expanded.sum(1), min=1e-9)

def get_embeddings(texts, tokenizer, model, max_length=128):
    encoded = tokenizer(texts, padding=True, truncation=True, max_length=max_length, return_tensors='pt')
    with torch.no_grad():
        output = model(**encoded)
    emb = mean_pooling(output, encoded['attention_mask'])
    emb = torch.nn.functional.normalize(emb, p=2, dim=1)
    return emb.numpy()

class BertTriageEngine:
    def __init__(self):
        print("Initializing Dual-BERT Triage Engine (offline)...")
        # English: PubMedBERT
        en_path = find_model_path("microsoft/BiomedNLP-BiomedBERT-base-uncased-abstract-fulltext")
        self.en_tok = AutoTokenizer.from_pretrained(en_path, local_files_only=True)
        self.en_model = AutoModel.from_pretrained(en_path, use_safetensors=True, local_files_only=True)
        self.en_model.eval()

        # Vietnamese: PhoBERT
        vi_path = find_model_path("vinai/phobert-base-v2")
        self.vi_tok = AutoTokenizer.from_pretrained(vi_path, local_files_only=True)
        self.vi_model = AutoModel.from_pretrained(vi_path, use_safetensors=True, local_files_only=True)
        self.vi_model.eval()

        # Precompute prototype vectors
        print("Precomputing prototype semantic centroids...")
        self.vi_clin_vec = np.mean(get_embeddings(CLINICAL_PROTOTYPES_VI, self.vi_tok, self.vi_model), axis=0, keepdims=True)
        self.vi_admin_vec = np.mean(get_embeddings(ADMIN_PROTOTYPES_VI, self.vi_tok, self.vi_model), axis=0, keepdims=True)

        self.en_clin_vec = np.mean(get_embeddings(CLINICAL_PROTOTYPES_EN, self.en_tok, self.en_model), axis=0, keepdims=True)
        self.en_admin_vec = np.mean(get_embeddings(ADMIN_PROTOTYPES_EN, self.en_tok, self.en_model), axis=0, keepdims=True)
        print("Dual-BERT Triage Engine ready.\n")

    def clean_document_body(self, fm, body):
        clean_paras = []
        for p in body.split("\n\n"):
            p_strip = p.strip()
            if not p_strip:
                continue
            p_lower = p_strip.lower()
            if len(p_strip) < 250 and any(w in p_lower for w in [
                "đặt lịch", "hotline", "tải ứng dụng", "book appointment", "bấm vào đây để xem",
                "xem chi tiết danh sách", "fanpage bệnh viện", "chúc mừng ngày quốc tế phụ nữ"
            ]):
                continue
            clean_paras.append(p)
        return fm + "\n\n".join(clean_paras).strip() + "\n"

def run(input_dir, output_dir):
    start_time = time.time()
    os.makedirs(output_dir, exist_ok=True)
    engine = BertTriageEngine()

    files = sorted(glob.glob(os.path.join(input_dir, "*.raw")) + glob.glob(os.path.join(input_dir, "*.md")))
    print(f"Starting batched Dual-BERT Triage on {len(files)} documents in {input_dir}...")

    candidates = []
    rejected_count = 0
    reasons = {}

    for f in files:
        with open(f, 'r', encoding='utf-8') as fp:
            content = fp.read()

        parts = content.split("---\n", 2)
        if len(parts) >= 3:
            fm = "---\n" + parts[1] + "---\n\n"
            body = parts[2]
            m_lang = re.search(r"^language:\s*(.*)$", parts[1], re.M)
            lang = m_lang.group(1).strip().lower() if m_lang else "vi"
            m_title = re.search(r"^title:\s*(.*)$", parts[1], re.M)
            title = m_title.group(1).strip() if m_title else ""
        else:
            fm = ""
            body = content
            lang = "vi"
            title = ""

        # 1. Structural link density gate
        total_len = len(body)
        links_text = "".join(re.findall(r"\[([^\]]+)\]\([^\)]+\)", body))
        link_ratio = len(links_text) / (total_len + 1)
        if link_ratio > 0.35 and total_len > 800:
            rejected_count += 1
            reasons["INDEX_PAGE"] = reasons.get("INDEX_PAGE", 0) + 1
            continue

        # 2. Minimum length gate
        lead_paras = [p.strip() for p in body.split("\n\n") if len(p.strip()) > 30][:3]
        lead_text = title + ". " + " ".join(lead_paras)
        if len(lead_text.strip()) < 50:
            rejected_count += 1
            reasons["TOO_SHORT"] = reasons.get("TOO_SHORT", 0) + 1
            continue

        candidates.append({
            "path": f,
            "filename": os.path.basename(f),
            "fm": fm,
            "body": body,
            "lang": lang,
            "lead": lead_text[:400]
        })

    print(f"Pre-filtering complete: {len(candidates)} candidates passed structural gates ({rejected_count} dropped).")

    # Group candidates by language
    vi_candidates = [c for c in candidates if c["lang"] != "en"]
    en_candidates = [c for c in candidates if c["lang"] == "en"]

    approved_count = 0
    batch_size = 32

    # Process Vietnamese batch
    if vi_candidates:
        print(f"Running PhoBERT batch inference on {len(vi_candidates)} Vietnamese documents...")
        for i in range(0, len(vi_candidates), batch_size):
            batch = vi_candidates[i:i+batch_size]
            texts = [c["lead"] for c in batch]
            embs = get_embeddings(texts, engine.vi_tok, engine.vi_model)
            sim_clin = np.dot(embs, engine.vi_clin_vec.T).squeeze(-1)
            sim_admin = np.dot(embs, engine.vi_admin_vec.T).squeeze(-1)
            scores = 1.0 / (1.0 + np.exp(-10.0 * (sim_clin - sim_admin)))

            for idx, c in enumerate(batch):
                score = float(scores[idx]) if len(batch) > 1 else float(scores)
                if score >= 0.48:
                    approved_count += 1
                    cleaned = engine.clean_document_body(c["fm"], c["body"])
                    out_name = os.path.splitext(c["filename"])[0] + ".md"
                    with open(os.path.join(output_dir, out_name), 'w', encoding='utf-8') as fp:
                        fp.write(cleaned)
                else:
                    rejected_count += 1
                    reasons["NON_CLINICAL_VI"] = reasons.get("NON_CLINICAL_VI", 0) + 1

            processed = min(i + batch_size, len(vi_candidates))
            if processed % 128 == 0 or processed == len(vi_candidates):
                print(f"  PhoBERT: {processed}/{len(vi_candidates)} processed...")

    # Process English batch
    if en_candidates:
        print(f"Running PubMedBERT batch inference on {len(en_candidates)} English documents...")
        for i in range(0, len(en_candidates), batch_size):
            batch = en_candidates[i:i+batch_size]
            texts = [c["lead"] for c in batch]
            embs = get_embeddings(texts, engine.en_tok, engine.en_model)
            sim_clin = np.dot(embs, engine.en_clin_vec.T).squeeze(-1)
            sim_admin = np.dot(embs, engine.en_admin_vec.T).squeeze(-1)
            scores = 1.0 / (1.0 + np.exp(-10.0 * (sim_clin - sim_admin)))

            for idx, c in enumerate(batch):
                score = float(scores[idx]) if len(batch) > 1 else float(scores)
                if score >= 0.48:
                    approved_count += 1
                    cleaned = engine.clean_document_body(c["fm"], c["body"])
                    out_name = os.path.splitext(c["filename"])[0] + ".md"
                    with open(os.path.join(output_dir, out_name), 'w', encoding='utf-8') as fp:
                        fp.write(cleaned)
                else:
                    rejected_count += 1
                    reasons["NON_CLINICAL_EN"] = reasons.get("NON_CLINICAL_EN", 0) + 1

            processed = min(i + batch_size, len(en_candidates))
            if processed % 128 == 0 or processed == len(en_candidates):
                print(f"  PubMedBERT: {processed}/{len(en_candidates)} processed...")

    duration = time.time() - start_time
    print(f"\n=== DUAL-BERT TRIAGE SUMMARY (Completed in {duration:.1f}s) ===")
    print(f"Total Evaluated: {len(files)}")
    print(f"Approved Clinical Documents: {approved_count}")
    print(f"Rejected: {rejected_count}")
    print("Rejection Breakdown:", reasons)

if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: bert_triage.py <input-dir> <output-dir>")
        sys.exit(1)
    run(sys.argv[1], sys.argv[2])
