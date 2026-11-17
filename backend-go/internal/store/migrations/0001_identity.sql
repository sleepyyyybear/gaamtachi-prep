-- +goose Up
-- MySQL 8.0.16 or newer (CHECK constraints are enforced from that version). All times are UTC:
-- the connection sets time_zone to +00:00 and the application always passes explicit values.
CREATE TABLE advisor_accounts (
  subject_hash VARBINARY(64) NOT NULL,
  consent_at   DATETIME(6)   NULL,
  created_at   DATETIME(6)   NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (subject_hash)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE advisor_usage (
  subject_hash   VARBINARY(64) NOT NULL,
  month          DATE          NOT NULL,
  question_count INT           NOT NULL DEFAULT 0,
  PRIMARY KEY (subject_hash, month),
  CONSTRAINT advisor_usage_account_fk FOREIGN KEY (subject_hash)
    REFERENCES advisor_accounts (subject_hash) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE sessions (
  token_hash   VARBINARY(64) NOT NULL,
  subject_hash VARBINARY(64) NOT NULL,
  provider     VARCHAR(16)   NOT NULL,
  expires_at   DATETIME(6)   NOT NULL,
  revoked_at   DATETIME(6)   NULL,
  created_at   DATETIME(6)   NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
  PRIMARY KEY (token_hash),
  KEY sessions_subject_idx (subject_hash),
  KEY sessions_expires_idx (expires_at),
  CONSTRAINT sessions_provider_chk CHECK (provider IN ('google','apple'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- +goose Down
DROP TABLE sessions;
DROP TABLE advisor_usage;
DROP TABLE advisor_accounts;
