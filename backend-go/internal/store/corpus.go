package store

import (
	"context"
	"database/sql"
	"errors"

	"github.com/gaamtachi/advisor/internal/corpus"
)

// Catalog implements corpus.Catalog on MySQL.
type Catalog struct{ s *Store }

func (s *Store) Catalog() *Catalog { return &Catalog{s} }

func (c *Catalog) Checksum(ctx context.Context, docID string) (string, bool, error) {
	var sum string
	err := c.s.db.QueryRowContext(ctx, `SELECT checksum FROM corpus_documents WHERE id = ?`, docID).Scan(&sum)
	if errors.Is(err, sql.ErrNoRows) {
		return "", false, nil
	}
	return sum, err == nil, err
}

// Save replaces the document and its passages in one transaction.
func (c *Catalog) Save(ctx context.Context, d corpus.Doc, pieces []corpus.Piece) error {
	tx, err := c.s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback() //nolint:errcheck
	if _, err := tx.ExecContext(ctx,
		`INSERT INTO corpus_documents (id, title, version, language, source, checksum, updated_at, doc_type, license)
		 VALUES (?,?,?,?,?,?,?,?,?)
		 ON DUPLICATE KEY UPDATE source = VALUES(source), checksum = VALUES(checksum), updated_at = VALUES(updated_at), doc_type = VALUES(doc_type), license = VALUES(license)`,
		d.ID, d.Title, d.Version, d.Language, d.Source, d.Checksum, c.s.utc(), d.DocType, d.License); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM corpus_chunks WHERE document_id = ?`, d.ID); err != nil {
		return err
	}
	for _, p := range pieces {
		if _, err := tx.ExecContext(ctx,
			`INSERT INTO corpus_chunks (id, document_id, idx, content) VALUES (?,?,?,?)`,
			p.ID, d.ID, p.Index, p.Text); err != nil {
			return err
		}
	}
	return tx.Commit()
}
