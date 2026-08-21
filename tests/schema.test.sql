-- tests/schema.test.sql
-- 20 pgTAP assertions covering the retrieval spec for incident_chunks.
-- Run against a database that has already had migrations/001_retrieval_schema.sql applied.

CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(20);

-- 1. The pgvector extension must be enabled: without it, vector(1536) does not exist.
SELECT has_extension('vector', 'pgvector extension is enabled');

-- 2. The retrieval table exists.
SELECT has_table('public', 'incident_chunks', 'incident_chunks table exists');

-- 3. It has a primary key.
SELECT has_pk('public', 'incident_chunks', 'incident_chunks has a primary key');

-- 4. PK is BIGSERIAL -> bigint, not SERIAL -> integer.
SELECT col_type_is('public', 'incident_chunks', 'id', 'bigint',
  'incident_chunks.id is bigint (BIGSERIAL)');

-- 5. FK column type matches incidents.id (bigint), not integer.
SELECT col_type_is('public', 'incident_chunks', 'incident_id', 'bigint',
  'incident_chunks.incident_id is bigint');

-- 6. A chunk always belongs to an incident.
SELECT col_not_null('public', 'incident_chunks', 'incident_id',
  'incident_chunks.incident_id is NOT NULL');

-- 7. The foreign key back to the authoritative table exists.
SELECT fk_ok('public', 'incident_chunks', 'incident_id', 'public', 'incidents', 'id',
  'incident_chunks.incident_id references incidents(id)');

-- 8. Deleting an incident must delete its derived chunks (confdeltype 'c' = CASCADE).
SELECT is(
  (SELECT c.confdeltype
     FROM pg_constraint c
     JOIN pg_class t ON t.oid = c.conrelid
    WHERE t.relname = 'incident_chunks'
      AND c.contype = 'f'
      AND c.conkey = ARRAY[(SELECT attnum FROM pg_attribute
                             WHERE attrelid = 'public.incident_chunks'::regclass
                               AND attname = 'incident_id')]),
  'c'::"char",
  'incident_id foreign key is ON DELETE CASCADE');

-- 9. The embedded source text is required.
SELECT col_not_null('public', 'incident_chunks', 'chunk_text',
  'incident_chunks.chunk_text is NOT NULL');

-- 10. The embedding is a real pgvector column of the right dimensionality.
SELECT col_type_is('public', 'incident_chunks', 'embedding', 'vector(1536)',
  'incident_chunks.embedding is vector(1536)');

-- 11. Every chunk row must carry its vector.
SELECT col_not_null('public', 'incident_chunks', 'embedding',
  'incident_chunks.embedding is NOT NULL');

-- 12-13. Denormalised filter metadata: team_id.
SELECT col_type_is('public', 'incident_chunks', 'team_id', 'bigint',
  'incident_chunks.team_id is bigint');
SELECT col_not_null('public', 'incident_chunks', 'team_id',
  'incident_chunks.team_id is NOT NULL');

-- 14-15. Denormalised filter metadata: severity.
SELECT col_type_is('public', 'incident_chunks', 'severity', 'text',
  'incident_chunks.severity is text');
SELECT col_not_null('public', 'incident_chunks', 'severity',
  'incident_chunks.severity is NOT NULL');

-- 16-17. created_at is an absolute point in time and always populated.
SELECT col_type_is('public', 'incident_chunks', 'created_at', 'timestamp with time zone',
  'incident_chunks.created_at is timestamptz');
SELECT col_not_null('public', 'incident_chunks', 'created_at',
  'incident_chunks.created_at is NOT NULL');
-- 18. The rejected shape is gone: no single embedding bolted onto incidents.
SELECT hasnt_column('public', 'incidents', 'embedding',
  'incidents.embedding (rejected single-embedding shape) has been removed');

-- 19. HNSW ANN index on the embedding using vector_cosine_ops.
SELECT ok(
  EXISTS (
    SELECT 1 FROM pg_indexes
     WHERE schemaname = 'public'
       AND tablename  = 'incident_chunks'
       AND indexname  = 'idx_incident_chunks_embedding'
       AND indexdef ILIKE '%USING hnsw%'
       AND indexdef ILIKE '%vector_cosine_ops%'),
  'idx_incident_chunks_embedding is an HNSW index using vector_cosine_ops');

-- 20. Plain B-tree index on the FK column for re-embedding and cascade lookups.
SELECT ok(
  EXISTS (
    SELECT 1 FROM pg_indexes
     WHERE schemaname = 'public'
       AND tablename  = 'incident_chunks'
       AND indexname  = 'idx_incident_chunks_incident_id'
       AND indexdef ILIKE '%USING btree%'
       AND indexdef ILIKE '%(incident_id)%'),
  'idx_incident_chunks_incident_id is a B-tree index on incident_id');

SELECT * FROM finish();

ROLLBACK;
