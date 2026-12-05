// Tests for the staging tool. Run: node --test tools/docs-stage.test.mjs
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, test } from 'node:test';
import { main } from './docs-stage.mjs';

let scratch, root, stage, backup;

beforeEach(() => {
  scratch = mkdtempSync(path.join(tmpdir(), 'docs-stage-'));
  root = path.join(scratch, 'repository');
  stage = path.join(scratch, 'stage');
  backup = path.join(scratch, 'backup');
  write(root, 'docs/DESIGN.md', '# Design\n\nOne.\n');
  write(root, 'docs/adr/0001-first.md', '# 0001\n');
  write(root, 'platform/edge/main.go', 'package main\n');
});
afterEach(() => rmSync(scratch, { recursive: true, force: true }));

function write(base, file, text) {
  mkdirSync(path.dirname(path.join(base, file)), { recursive: true });
  writeFileSync(path.join(base, file), text);
}
const read = (base, file) => readFileSync(path.join(base, file), 'utf8');
const staged = (file) => path.join(stage, 'files', file);

// Runs the command line with this test's repository and backup, and collects what it prints.
function run(...args) {
  let out = '';
  let err = '';
  const code = main(args, {
    root,
    backup,
    out: { write: (text) => (out += text) },
    err: { write: (text) => (err += text) },
  });
  return { code, out, err };
}

test('a second stage of an edited path keeps the edit', () => {
  assert.equal(run('stage', stage, 'docs/DESIGN.md').code, 0);
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\nTwo.\n');
  const again = run('stage', stage, 'docs/DESIGN.md');
  assert.equal(again.code, 0);
  assert.match(again.out, /already staged/);
  assert.equal(readFileSync(staged('docs/DESIGN.md'), 'utf8'), '# Design\n\nTwo.\n');
});

test('apply copies an edited file whose base the checkout holds, and skips one it already holds', () => {
  run('stage', stage, 'docs/DESIGN.md', 'docs/adr/0001-first.md');
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\nTwo.\n');
  writeFileSync(staged('docs/adr/0001-first.md'), '# 0001\n\nAmended.\n');
  write(root, 'docs/adr/0001-first.md', '# 0001\n\nAmended.\n');
  const result = run('apply', stage);
  assert.equal(result.code, 0, result.out);
  assert.match(result.out, /copy +docs\/DESIGN\.md/);
  assert.match(result.out, /already +docs\/adr\/0001-first\.md/);
  assert.equal(read(root, 'docs/DESIGN.md'), '# Design\n\nTwo.\n');
});

test('a file that the checkout changed since staging stops the whole apply', () => {
  run('stage', stage, 'docs/DESIGN.md', 'docs/adr/0001-first.md');
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\nTwo.\n');
  writeFileSync(staged('docs/adr/0001-first.md'), '# 0001\n\nMine.\n');
  write(root, 'docs/adr/0001-first.md', '# 0001\n\nA peer.\n');
  const result = run('apply', stage);
  assert.equal(result.code, 1);
  assert.match(result.out, /conflict +docs\/adr\/0001-first\.md: changed in the checkout since it was staged/);
  assert.match(result.out, /nothing copied/);
  assert.equal(read(root, 'docs/DESIGN.md'), '# Design\n\nOne.\n');
});

test('a new file whose path exists, and a new record whose number is taken, stop apply', () => {
  run('stage', stage, 'docs/NEW.md', 'docs/adr/0001-second.md');
  write(stage, 'files/docs/NEW.md', '# New\n');
  write(stage, 'files/docs/adr/0001-second.md', '# 0001\n');
  write(root, 'docs/NEW.md', '# Somebody else\n');
  const result = run('apply', stage);
  assert.equal(result.code, 1);
  assert.match(result.out, /conflict +docs\/NEW\.md: exists in the checkout already/);
  assert.match(result.out, /conflict +docs\/adr\/0001-second\.md: number 0001 is taken by 0001-first\.md/);
  assert.equal(existsSync(path.join(root, 'docs/adr/0001-second.md')), false);
});

test('a second round checks against the hash of the first copy', () => {
  run('stage', stage, 'docs/DESIGN.md');
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\nTwo.\n');
  assert.equal(run('apply', stage).code, 0);
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\nThree.\n');
  const second = run('apply', stage);
  assert.equal(second.code, 0, second.out);
  assert.equal(read(root, 'docs/DESIGN.md'), '# Design\n\nThree.\n');
  write(root, 'docs/DESIGN.md', '# Design\n\nA peer.\n');
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\nFour.\n');
  assert.equal(run('apply', stage).code, 1);
});

test('--dry-run copies nothing, and a finding of the document check stops apply', () => {
  run('stage', stage, 'docs/DESIGN.md');
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\n[gone](./missing.md)\n');
  const checked = run('apply', stage);
  assert.equal(checked.code, 1);
  assert.match(checked.out, /docs\/DESIGN\.md:3: the link target does not exist: \.\/missing\.md/);
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\nTwo.\n');
  const dry = run('apply', stage, '--dry-run');
  assert.equal(dry.code, 0);
  assert.match(dry.out, /dry run: 1 file\(s\) would be copied/);
  assert.equal(read(root, 'docs/DESIGN.md'), '# Design\n\nOne.\n');
});

test('only the copied documents reach the backup, and a code file never does', () => {
  write(root, 'docs/OTHER.md', '# Other\n');
  run('stage', stage, 'docs/DESIGN.md', 'docs/OTHER.md', 'platform/edge/main.go');
  writeFileSync(staged('docs/DESIGN.md'), '# Design\n\nTwo.\n');
  writeFileSync(staged('platform/edge/main.go'), 'package main\n\nfunc main() {}\n');
  assert.equal(run('apply', stage).code, 0);
  assert.equal(read(backup, 'docs/DESIGN.md'), '# Design\n\nTwo.\n');
  assert.equal(existsSync(path.join(backup, 'docs/OTHER.md')), false);
  assert.equal(existsSync(path.join(backup, 'platform/edge/main.go')), false);
});

// A repository of Edge in the scratch directory, standing in for a worktree, with main.go committed.
// Returns the worktree and the commit.
function edgeWorktree() {
  const worktree = path.join(scratch, 'edge');
  const git = (...args) =>
    execFileSync('git', ['-c', 'core.autocrlf=false', '-c', 'user.name=test', '-c', 'user.email=test@example.com', '-C', worktree, ...args], { encoding: 'utf8' });
  write(worktree, 'main.go', 'package main\n');
  git('init', '--quiet');
  git('add', 'main.go');
  git('commit', '--quiet', '--message', 'base');
  return { worktree, commit: git('rev-parse', 'HEAD').trim() };
}

test('import takes the base from the commit, and a file new in the worktree has none', () => {
  const { worktree, commit } = edgeWorktree();
  write(worktree, 'main.go', 'package main\n\nfunc main() {}\n');
  write(worktree, 'websocket.go', 'package main\n');
  const imported = run('import', stage, 'platform/edge', worktree, commit);
  assert.equal(imported.code, 0, imported.out + imported.err);
  assert.equal(read(stage, 'base/platform/edge/main.go'), 'package main\n');
  assert.equal(existsSync(path.join(stage, 'base/platform/edge/websocket.go')), false);
  const result = run('apply', stage);
  assert.equal(result.code, 0, result.out);
  assert.equal(read(root, 'platform/edge/main.go'), 'package main\n\nfunc main() {}\n');
  assert.equal(read(root, 'platform/edge/websocket.go'), 'package main\n');
});

test('a second import into the same stage carries the next round, checked against the first copy', () => {
  const { worktree, commit } = edgeWorktree();
  write(worktree, 'main.go', 'package main\n\n// Two.\n');
  run('import', stage, 'platform/edge', worktree, commit);
  assert.equal(run('apply', stage).code, 0);
  write(worktree, 'main.go', 'package main\n\n// Three.\n');
  run('import', stage, 'platform/edge', worktree, commit);
  const second = run('apply', stage);
  assert.equal(second.code, 0, second.out + second.err);
  assert.equal(read(root, 'platform/edge/main.go'), 'package main\n\n// Three.\n');
  write(root, 'platform/edge/main.go', 'package main\n\n// A peer.\n');
  write(worktree, 'main.go', 'package main\n\n// Four.\n');
  run('import', stage, 'platform/edge', worktree, commit);
  assert.equal(run('apply', stage).code, 1);
  assert.equal(read(root, 'platform/edge/main.go'), 'package main\n\n// A peer.\n');
});
