-- +goose Up
ALTER TABLE corpus_documents
  ADD COLUMN doc_type VARCHAR(32) NOT NULL DEFAULT 'guideline',
  ADD COLUMN license VARCHAR(255) NOT NULL DEFAULT '';

ALTER TABLE corpus_documents
  ADD CONSTRAINT corpus_documents_doc_type_chk
  CHECK (doc_type IN ('guideline', 'book', 'education', 'research'));

-- +goose Down
ALTER TABLE corpus_documents DROP CHECK corpus_documents_doc_type_chk;
ALTER TABLE corpus_documents DROP COLUMN doc_type, DROP COLUMN license;
