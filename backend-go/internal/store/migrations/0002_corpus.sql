-- +goose Up
-- Guideline text is the source of truth here; Qdrant holds a searchable copy that
-- `advisor ingest` rebuilds from these tables. No personal data lives in these tables.
-- Titles compare exactly (utf8mb4_bin), so two Vietnamese titles that differ only by a mark
-- are two documents.
CREATE TABLE corpus_documents (
  id         CHAR(36)     NOT NULL,
  title      VARCHAR(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  version    VARCHAR(64)  NOT NULL DEFAULT '',
  language   VARCHAR(8)   NOT NULL,
  source     VARCHAR(1024) NOT NULL DEFAULT '',
  checksum   VARCHAR(128) NOT NULL,
  updated_at DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (id),
  UNIQUE KEY corpus_documents_title_uq (title, version, language),
  CONSTRAINT corpus_documents_language_chk CHECK (language IN ('en','vi'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE corpus_chunks (
  id          CHAR(36)   NOT NULL,
  document_id CHAR(36)   NOT NULL,
  idx         INT        NOT NULL,
  content     MEDIUMTEXT NOT NULL,
  PRIMARY KEY (id),
  UNIQUE KEY corpus_chunks_doc_idx_uq (document_id, idx),
  CONSTRAINT corpus_chunks_document_fk FOREIGN KEY (document_id)
    REFERENCES corpus_documents (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- +goose Down
DROP TABLE corpus_chunks;
DROP TABLE corpus_documents;
