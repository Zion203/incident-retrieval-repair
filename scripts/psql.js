// Thin wrapper around psql that works either with a local PostgreSQL client
// or, when psql is not on PATH, by exec'ing into a pgvector Docker container.
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');

const DB_NAME = process.env.PGDATABASE_TEST || 'incident_retrieval_test';
const USER = process.env.PGUSER || 'postgres';
const PASSWORD = process.env.PGPASSWORD || 'postgres';
const HOST = process.env.PGHOST || 'localhost';
const PORT = process.env.PGPORT || '5432';
const CONTAINER = process.env.PG_CONTAINER || 'incident-pg';

function hasLocalPsql() {
  const probe = spawnSync('psql', ['--version'], { shell: true, encoding: 'utf8' });
  return probe.status === 0;
}

const LOCAL = hasLocalPsql();

// Run SQL (a literal string or the contents of a file) against `database`.
function psql(database, { sql, file } = {}) {
  const input = file ? fs.readFileSync(file, 'utf8') : sql;
  const args = ['-v', 'ON_ERROR_STOP=1', '-U', USER, '-d', database, '-f', '-'];
  const result = LOCAL
    ? spawnSync('psql', ['-h', HOST, '-p', PORT, ...args], {
        input, encoding: 'utf8', env: { ...process.env, PGPASSWORD: PASSWORD },
      })
    : spawnSync('docker', ['exec', '-i', '-e', `PGPASSWORD=${PASSWORD}`, CONTAINER, 'psql', ...args], {
        input, encoding: 'utf8',
      });

  if (result.error) {
    throw new Error(
      `Could not run psql (${LOCAL ? 'local client' : `docker container "${CONTAINER}"`}): ${result.error.message}`,
    );
  }
  return result;
}

module.exports = { psql, DB_NAME, LOCAL, CONTAINER };
