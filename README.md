# incident-retrieval-repair

Retrieval schema for the incident-management platform's "similar past incidents" feature.

`migrations/001_retrieval_schema.sql` currently contains a broken first draft of the
`incident_chunks` table. Fix it against the retrieval spec and make the pgTAP suite pass.

## Setup

Requires PostgreSQL with the pgvector and pgTAP extensions available.

```bash
npm run db:up      # docker run --name incident-pg -e POSTGRES_PASSWORD=postgres -p 5432:5432 -d pgvector/pgvector:pg16
npm run db:reset   # drops and recreates the incident_retrieval_test database
npm test           # runs the pgTAP schema tests
```
