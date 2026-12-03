// Tests of the pre-commit hook: node --test tools/git-hooks/pre-commit.test.mjs
// Each test stages files in a new repository whose tools/structure-check.mjs is a stub that records
// that it ran and exits with the code that the test gives it.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const hook = fileURLToPath(new URL('./pre-commit', import.meta.url));
const POINTER = 'e7e7b9bb1e088534199821bf071a83e6d7553030';

function git(cwd, ...args) {
  const result = spawnSync('git', args, { cwd, encoding: 'utf8' });
  assert.equal(result.status, 0, `git ${args.join(' ')}: ${result.stderr}`);
}

// A repository whose structure check exits with code, and the file that the check writes when it runs.
function repository(t, code) {
  const dir = mkdtempSync(path.join(tmpdir(), 'pre-commit-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  git(dir, 'init', '--quiet');
  const ran = path.join(dir, 'ran');
  mkdirSync(path.join(dir, 'tools'));
  writeFileSync(
    path.join(dir, 'tools/structure-check.mjs'),
    `import { writeFileSync } from 'node:fs';\nwriteFileSync(${JSON.stringify(ran)}, '');\nprocess.exit(${code});\n`,
  );
  return { dir, ran };
}

function stage(dir, file, text) {
  writeFileSync(path.join(dir, file), text);
  git(dir, 'add', file);
}

function runHook(dir) {
  const result = spawnSync('sh', [hook], { cwd: dir, encoding: 'utf8' });
  return { code: result.status, err: result.stderr };
}

test('a commit of other files passes without the structure check', (t) => {
  const { dir, ran } = repository(t, 1);
  stage(dir, 'README.md', 'text\n');
  assert.deepEqual(runHook(dir), { code: 0, err: '' });
  assert.equal(existsSync(ran), false);
});

test('a staged manifest runs the structure check, and its failure refuses the commit', (t) => {
  const { dir, ran } = repository(t, 1);
  stage(dir, 'version-manifest.yaml', 'contracts: null\n');
  const { code, err } = runHook(dir);
  assert.equal(code, 1);
  assert.match(err, /the structure check refused this commit/);
  assert.equal(existsSync(ran), true);
});

test('a staged .gitmodules runs the structure check, and its pass lets the commit go on', (t) => {
  const { dir, ran } = repository(t, 0);
  stage(dir, '.gitmodules', '');
  assert.deepEqual(runHook(dir), { code: 0, err: '' });
  assert.equal(existsSync(ran), true);
});

test('a staged submodule pointer runs the structure check', (t) => {
  const { dir, ran } = repository(t, 1);
  git(dir, 'update-index', '--add', '--cacheinfo', `160000,${POINTER},platform/edge`);
  assert.equal(runHook(dir).code, 1);
  assert.equal(existsSync(ran), true);
});

test('a staged change to the check or to the standard it reads runs the structure check', (t) => {
  const check = repository(t, 1);
  git(check.dir, 'add', 'tools/structure-check.mjs');
  assert.equal(runHook(check.dir).code, 1);
  assert.equal(existsSync(check.ran), true);
  const standard = repository(t, 0);
  mkdirSync(path.join(standard.dir, 'docs'));
  stage(standard.dir, 'docs/LAYOUT.md', '# Layout\n');
  assert.equal(runHook(standard.dir).code, 0);
  assert.equal(existsSync(standard.ran), true);
});
