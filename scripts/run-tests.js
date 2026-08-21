// Runs the pgTAP suite and fails the process on any failing assertion.
const { psql, DB_NAME } = require('./psql');

const result = psql(DB_NAME, { file: 'tests/schema.test.sql' });
const output = `${result.stdout || ''}${result.stderr || ''}`;
process.stdout.write(output);

const failures = output.split('\n').filter((line) => /^not ok\b/.test(line.trim()));
if (result.status !== 0 || failures.length > 0) {
  console.error(`\n${failures.length} failing assertion(s).`);
  process.exit(1);
}
console.log('\nAll assertions passed.');
