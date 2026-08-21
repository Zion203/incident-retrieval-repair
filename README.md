# incident-retrieval-repair

Retrieval storage for the incident-management platform's "similar past incidents"
feature: when a responder opens a new incident, the system surfaces the three most
similar past incidents and their resolutions so an assistant can draft a grounded summary.

`incidents` is authoritative. `incident_chunks` is **derived data** — chunked incident
text, each chunk embedded into a 1,536-dimension vector, searched by cosine similarity
with relational filters (hybrid retrieval).

## Setup

Requires PostgreSQL with the pgvector and pgTAP extensions available.

```bash
# 1. Postgres with pgvector
docker run --name incident-pg -e POSTGRES_PASSWORD=postgres -p 5432:5432 -d pgvector/pgvector:pg16

# 2. pgTAP (the pgvector image is postgres:16, which does not ship pgTAP)
docker exec -u root incident-pg bash -c "apt-get update -qq && apt-get install -y -qq postgresql-16-pgtap"

# 3. Migrate and test
npm run db:reset   # drops and recreates the incident_retrieval_test database
npm test           # runs the 20 pgTAP schema assertions
```

`npm test` uses a local `psql` if one is on `PATH`, and otherwise falls back to
`docker exec` against the `incident-pg` container.

## Schema

```sql
CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE incident_chunks (
  id          BIGSERIAL PRIMARY KEY,
  incident_id BIGINT NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
  chunk_text  TEXT NOT NULL,
  embedding   vector(1536) NOT NULL,
  team_id     BIGINT NOT NULL,
  severity    TEXT NOT NULL,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_incident_chunks_embedding
  ON incident_chunks USING hnsw (embedding vector_cosine_ops);
CREATE INDEX idx_incident_chunks_incident_id
  ON incident_chunks (incident_id);
```

## Retrieval-Model Decisions

### Decision 1: Embedding storage — `vector(1536) NOT NULL`, not `TEXT`

**Spec said:** each chunk is embedded into a 1,536-dimension vector, and chunks are
searched by similarity.

**Schema decided:** `embedding vector(1536) NOT NULL`, backed by
`CREATE EXTENSION IF NOT EXISTS vector;` at the top of the migration and an HNSW index
`USING hnsw (embedding vector_cosine_ops)`.

**Reason:** `TEXT` (or JSON, or `float8[]`) can *hold* 1,536 numbers but Postgres cannot
*search* them. The distance operators (`<=>`, `<->`) and the ANN access methods (HNSW,
IVFFlat) are defined on the pgvector `vector` type only. Stored as text, every "similar
incidents" query degrades to a sequential scan that parses each row's string back into
floats in application code — O(rows) per incident open, with no index able to help, and
no protection against a row landing with 1,535 dimensions or non-numeric junk in it. The
declared dimensionality is the constraint that makes a wrong-model embedding fail at write
time instead of silently poisoning retrieval. `NOT NULL` follows from the same logic: a
chunk row with no vector is unreachable by the only query this table exists to serve, so
it is not a valid row. The extension declaration is part of the decision, not boilerplate —
without it the column type does not exist and the migration cannot run at all.

### Decision 2: `ON DELETE CASCADE` on `incident_id`

**Spec said:** the retrieval store is derived data; the authoritative records live in
`incidents`; a chunk has no meaning without its incident.

**Schema decided:** `incident_id BIGINT NOT NULL REFERENCES incidents(id) ON DELETE CASCADE` —
matching the `bigint` width of `incidents.id`, explicitly `NOT NULL`, with an explicit
delete rule rather than the `NO ACTION` default.

**Reason:** derived data must not outlive its source. Under the default `NO ACTION`, deleting
an incident either errors out (blocking legitimate deletes and GDPR-style erasure requests)
or, if the FK were omitted entirely, leaves orphaned chunks that keep answering similarity
queries — the retrieval layer would surface text from an incident that no longer exists and
the assistant would ground a summary in a deleted record. `CASCADE` is the correct rule
specifically *because* the table is derived: the chunks can always be rebuilt by re-chunking
and re-embedding, so there is nothing to preserve. `INTEGER` would have been a second,
quieter bug — it silently caps the FK at 2.1 billion while the parent key is 64-bit, so the
relationship breaks the day `incidents.id` crosses that boundary.
`idx_incident_chunks_incident_id` exists partly to serve this cascade: without an index on
the referencing column, every incident delete triggers a full scan of `incident_chunks`.

### Decision 3: Denormalised filter metadata — `team_id` and `severity` on the chunk row

**Spec said:** chunks are searched by similarity **with relational filters** (hybrid retrieval).

**Schema decided:** copy `team_id BIGINT NOT NULL` and `severity TEXT NOT NULL` onto every
chunk row, duplicating what already lives on the parent incident.

**Reason:** this is a deliberate, narrow denormalisation, and the alternative is worse. If the
filters live only on `incidents`, every retrieval query must join `incident_chunks` back to
`incidents` and filter *after* the ANN index has already chosen its candidates — the HNSW scan
returns, say, the 3 nearest chunks overall, the join then discards the ones from other teams,
and the query comes back with fewer than 3 results (or none). Over-fetching to compensate makes
the recall problem a tuning guess. With the columns on the chunk row, the filter is evaluated
in the same scan as the similarity ordering, so "three most similar incidents *for this team*"
is one index-backed query. The duplication is safe here because the retrieval store is derived
and rebuilt rather than edited: `team_id` and `severity` are written once by the embedding
pipeline from the parent incident, and a change to either is handled by re-embedding, which is
the same path that already keeps `chunk_text` and `embedding` current. `NOT NULL` on both is
what makes the filter trustworthy — a NULL `team_id` is a chunk that silently drops out of every
team-scoped search.

## Rejected Shape

### Shape: a single `incidents.embedding` column (one embedding per incident)

**What it was:** `ALTER TABLE incidents ADD COLUMN embedding TEXT;` — one embedding bolted
directly onto the authoritative table, with the whole incident represented by a single vector.
It has been removed entirely; embeddings live per-chunk in `incident_chunks`.

**Why rejected:** it collapses chunking. An incident's `description` is long and
multi-paragraph — symptoms, a timeline, mitigation steps, root cause, the final resolution.
Forcing all of that through one embedding call produces the *average* of several unrelated
topics: a vector that sits in the semantic space between "elevated p99 latency on checkout"
and "rolled back the deploy and cleared the Redis cache", and is therefore close to neither.
Long text also exceeds the embedding model's context window, so the tail — which is usually
where the *resolution* lives, the single most valuable part for this feature — gets truncated
and never enters the vector at all. Storing it as `TEXT` on top of that carries every problem
in Decision 1. It also puts mutable derived data on the authoritative table, so re-embedding
becomes an `UPDATE` against the incidents responders are actively reading and writing.

**What would break:** retrieval granularity. The feature's whole job is to surface *how a
similar incident was resolved*; with one averaged vector per incident, a query about a specific
symptom matches incidents whose overall "topic blend" happens to be similar rather than
incidents that actually contain that symptom, and the assistant is handed an entire
multi-paragraph description as context instead of the specific resolution paragraph — so it
grounds its summary in mostly-irrelevant text. Concretely: two incidents that both mention a
Redis cache in passing while being about completely different failures score as near neighbours,
while the one incident whose resolution paragraph is a near-exact match for the current symptom
ranks below them, because that paragraph was diluted by the other 90% of its description or
truncated away. The three results the responder sees are then plausible-looking and wrong. The
shape also has no way back: with one row per incident there is nothing to point at as "the
matching passage", no per-chunk provenance for citation, and no way to re-embed or re-chunk a
single section without recomputing the whole incident.

## Tests

20 pgTAP assertions in `tests/schema.test.sql` cover the extension, every column's type and
nullability, the FK target and its `ON DELETE CASCADE` rule, the removal of the rejected
`incidents.embedding` column, and both required indexes (HNSW + `vector_cosine_ops`, and the
B-tree on `incident_id`).
