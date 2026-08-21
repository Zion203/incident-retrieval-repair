// Drops and recreates the test database, then applies the migration.
const { psql, DB_NAME, LOCAL, CONTAINER } = require('./psql');

console.log(`Resetting ${DB_NAME} via ${LOCAL ? 'local psql' : `docker container "${CONTAINER}"`}...`);

const drop = psql('postgres', { sql: `DROP DATABASE IF EXISTS ${DB_NAME} WITH (FORCE);` });
if (drop.status !== 0) {
  process.stderr.write(drop.stderr || drop.stdout);
  process.exit(1);
}

const create = psql('postgres', { sql: `CREATE DATABASE ${DB_NAME};` });
if (create.status !== 0) {
  process.stderr.write(create.stderr || create.stdout);
  process.exit(1);
}

const migrate = psql(DB_NAME, { file: 'migrations/001_retrieval_schema.sql' });
process.stdout.write(migrate.stdout);
if (migrate.status !== 0) {
  process.stderr.write(migrate.stderr);
  process.exit(1);
}

console.log(`${DB_NAME} recreated and migrated.`);
