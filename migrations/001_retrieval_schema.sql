-- migrations/001_retrieval_schema.sql (CURRENT — BROKEN)

-- MISSING: CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE incidents (
  id          BIGSERIAL PRIMARY KEY,
  title       TEXT NOT NULL,
  description TEXT NOT NULL,
  team_id     BIGINT NOT NULL,
  severity    TEXT NOT NULL CHECK (severity IN ('P1','P2','P3','P4')),
  status      TEXT NOT NULL CHECK (status IN ('open','ack','resolved','closed')) DEFAULT 'open',
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE incident_chunks (
  id          SERIAL PRIMARY KEY,                 -- wrong: should be BIGSERIAL
  incident_id INTEGER REFERENCES incidents(id),   -- wrong: wrong type, missing NOT NULL, missing ON DELETE
  chunk_text  TEXT,                               -- wrong: missing NOT NULL
  embedding   TEXT,                               -- wrong: should be vector(1536) NOT NULL, not TEXT
  -- MISSING: team_id   BIGINT NOT NULL   (filter metadata)
  -- MISSING: severity  TEXT   NOT NULL   (filter metadata)
  created_at  TIMESTAMP DEFAULT now()             -- wrong: should be TIMESTAMPTZ NOT NULL
);

-- BUG: single embedding bolted onto incidents — rejected shape
ALTER TABLE incidents ADD COLUMN embedding TEXT;  -- wrong: an incident's long text needs
                                                  -- multiple chunks, each its own vector.
                                                  -- One embedding per incident is the wrong model.

-- MISSING: ANN index on incident_chunks.embedding (HNSW, vector_cosine_ops)
-- MISSING: B-tree index on incident_chunks.incident_id
