// usage: (cd tests/graphql && npm ci) && node tests/graphql/validate.js <ghtrack-script> — validates every NAME_Q='…' GraphQL query in it against GitHub's
// public schema (@octokit/graphql-schema SDL). assumeValid*: the SDL itself has a few duplicate/deprecation quirks.
const fs = require('fs'), path = require('path');
const { buildSchema, parse, validate } = require('graphql');
const sdl = fs.readFileSync(path.join(__dirname, 'node_modules/@octokit/graphql-schema/schema.graphql'), 'utf8');
const schema = buildSchema(sdl, { assumeValidSDL: true, assumeValid: true });
const src = fs.readFileSync(process.argv[2], 'utf8');
let bad = 0, n = 0;
for (const m of src.matchAll(/^([A-Z_]+_Q)='([^']*)'/gm)) {
  n++;
  let errs;
  try { errs = validate(schema, parse(m[2])); } catch (e) { errs = [e]; }
  console.log(`${errs.length ? '✗' : '✓'} ${m[1]}`);
  for (const e of errs) { bad++; console.log('    ' + e.message); }
}
console.log(`${n} queries, ${bad} errors`); process.exit(bad || !n ? 1 : 0);
