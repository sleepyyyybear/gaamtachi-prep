from __future__ import annotations

import logging
from typing import Dict, Optional

logger = logging.getLogger(__name__)

VI_MODEL = "vinai/phobert-base-v2"
EN_MODEL = "microsoft/BiomedNLP-BiomedBERT-base-uncased-abstract-fulltext"

CLINICAL_PROTOTYPES_VI = (
    "Chẩn đoán, điều trị, triệu chứng bệnh lý và phác đồ điều trị y khoa lâm sàng.",
    "Bệnh học, nguyên nhân gây bệnh, biến chứng nguy hiểm, hướng dẫn dùng thuốc và chăm sóc bệnh nhân.",
    "Chỉ số xét nghiệm máu, kháng thể kháng nguyên, phòng ngừa nhiễm trùng và tiêm chủng vắc xin.",
)
ADMIN_PROTOTYPES_VI = (
    "Danh sách người thực hành khám bệnh, chữa bệnh cấp giấy phép hành nghề chứng chỉ.",
    "Hoạt động công đoàn, đoàn thanh niên, hội thi, văn nghệ thể thao, tết trung thu và từ thiện.",
    "Báo cáo kết quả đánh giá chất lượng bệnh viện, thông báo tuyển dụng và đấu thầu.",
    "Đặt lịch khám ngay, tải ứng dụng di động theo dõi hồ sơ bệnh án, liên hệ hotline tư vấn.",
)
CLINICAL_PROTOTYPES_EN = (
    "Clinical diagnosis, symptoms, etiology, treatment protocols, and pathology of medical diseases.",
    "Pharmacotherapy, drug dosages, medical complications, patient management, and disease prevention.",
    "Biomedical laboratory test results, diagnostic biomarkers, immunology, and clinical trial outcomes.",
)
ADMIN_PROTOTYPES_EN = (
    "Terms of use of the website, privacy policy, legal disclaimers, and copyright notices.",
    "How the organization is funded, financial accountability, administrative governance, and constitution.",
    "Campaign posters, advocacy materials, public awareness slogans, and WhatsApp support links.",
    "Alphabetical organization directory, list of health topic links without clinical content.",
)


class DualBertSemanticTriage:
    """Offline PhoBERT/PubMedBERT scorer for documents in the lexical gray zone."""

    def __init__(self):
        self._models: Dict[str, dict] = {}
        self._errors: Dict[str, str] = {}

    def score(self, text: str, language: str) -> Optional[float]:
        model_language = "en" if language.lower() == "en" else "vi"
        if model_language in self._errors:
            return None
        try:
            model_data = self._models.get(model_language)
            if model_data is None:
                model_data = self._load_model(model_language)
                self._models[model_language] = model_data
            embedding = self._embed(
                [text],
                model_data["torch"],
                model_data["tokenizer"],
                model_data["model"],
            )
            clinical_similarity = (embedding @ model_data["clinical_centroid"].T).item()
            admin_similarity = (embedding @ model_data["admin_centroid"].T).item()
            margin = model_data["torch"].tensor(10.0 * (clinical_similarity - admin_similarity))
            return float(model_data["torch"].sigmoid(margin).item())
        except Exception as exc:
            self._errors[model_language] = str(exc)
            logger.warning("%s semantic triage is unavailable: %s", model_language, exc)
            return None

    @staticmethod
    def _embed(texts, torch, tokenizer, model):
        encoded = tokenizer(
            texts,
            padding=True,
            truncation=True,
            max_length=128,
            return_tensors="pt",
        )
        with torch.no_grad():
            output = model(**encoded)
        token_embeddings = output[0]
        attention = encoded["attention_mask"].unsqueeze(-1).expand(token_embeddings.size()).float()
        embedding = (token_embeddings * attention).sum(1) / attention.sum(1).clamp(min=1e-9)
        return torch.nn.functional.normalize(embedding, p=2, dim=1)

    def _load_model(self, language: str) -> dict:
        try:
            import torch
            from transformers import AutoModel, AutoTokenizer
        except ImportError as exc:
            raise RuntimeError("install torch and transformers to run local semantic triage") from exc

        if language == "en":
            model_id = EN_MODEL
            clinical_prototypes = CLINICAL_PROTOTYPES_EN
            admin_prototypes = ADMIN_PROTOTYPES_EN
        else:
            model_id = VI_MODEL
            clinical_prototypes = CLINICAL_PROTOTYPES_VI
            admin_prototypes = ADMIN_PROTOTYPES_VI

        tokenizer = AutoTokenizer.from_pretrained(model_id, local_files_only=True)
        model = AutoModel.from_pretrained(model_id, use_safetensors=True, local_files_only=True)
        model.eval()
        clinical = self._embed([*clinical_prototypes], torch, tokenizer, model).mean(dim=0, keepdim=True)
        administrative = self._embed([*admin_prototypes], torch, tokenizer, model).mean(dim=0, keepdim=True)
        return {
            "torch": torch,
            "tokenizer": tokenizer,
            "model": model,
            "clinical_centroid": clinical,
            "admin_centroid": administrative,
        }