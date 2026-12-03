// Tests of the status report: node --test tools/repo-status.test.mjs
// They describe gathered states; gather itself reads Git and GitHub and runs by hand.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { describe } from './repo-status.mjs';

const A = 'a'.repeat(40);
const B = 'b'.repeat(40);
const RUN = { databaseId: 47208953265, headSha: A, status: 'completed', conclusion: 'success' };

// A sub-repository whose checkout, pointer and version tag agree.
const agreed = {
  dir: 'platform/edge',
  branch: 'HEAD',
  head: A,
  changed: 0,
  committed: A,
  staged: A,
  version: 'v0.1.2',
  tags: [
    { tag: 'v0.1.2', commit: A },
    { tag: 'v0.1.1', commit: B },
    { tag: 'v0.1.0', commit: B },
  ],
  pulls: [],
  pipeline: RUN,
};

test('a sub-repository whose checkout, pointer and tag agree has no note', () => {
  assert.deepEqual(describe({ repositories: [agreed], parentRun: RUN }), [
    'platform/edge',
    '  checkout  detached at aaaaaaa, clean',
    '  pointer   aaaaaaa committed',
    '  manifest  v0.1.2, whose tag names aaaaaaa: the pointer matches',
    '  tags      v0.1.2 aaaaaaa, v0.1.1 bbbbbbb',
    '  pulls     none open',
    '  pipeline  success on main at aaaaaaa (run 47208953265)',
    'parent CI   success on main at aaaaaaa (run 47208953265)',
  ]);
});

test('a pointer past the version tag and a checkout elsewhere are named', () => {
  const moved = { ...agreed, branch: 'main', head: B, changed: 3, committed: B, staged: B, pulls: [{ number: 9, headRefName: 'T16' }] };
  const lines = describe({ repositories: [moved], parentRun: { none: true } });
  assert.equal(lines[1], '  checkout  main at bbbbbbb, 3 changed files');
  assert.equal(
    lines[3],
    '  manifest  v0.1.2, whose tag names aaaaaaa: the pointer is elsewhere, which the structure check refuses (statement 7)',
  );
  assert.equal(lines[5], '  pulls     #9 T16');
  assert.equal(lines.at(-1), 'parent CI   no run on main');
  const elsewhere = describe({ repositories: [{ ...agreed, head: B }], parentRun: RUN });
  assert.equal(elsewhere[2], '  pointer   aaaaaaa committed, the checkout is elsewhere');
});

test('a staged pointer is shown and compared in place of the committed one', () => {
  const lines = describe({ repositories: [{ ...agreed, head: B, committed: B, staged: A }], parentRun: RUN });
  assert.equal(lines[2], '  pointer   bbbbbbb committed, aaaaaaa staged, the checkout is elsewhere');
  assert.equal(lines[3], '  manifest  v0.1.2, whose tag names aaaaaaa: the pointer matches');
});

test('a missing tag, no version, no checkout and no GitHub are each said', () => {
  const untagged = describe({ repositories: [{ ...agreed, tags: [] }], parentRun: null });
  assert.equal(untagged[3], '  manifest  v0.1.2, whose tag names none: no such tag here: fetch the tags');
  assert.equal(untagged[4], '  tags      none');
  assert.equal(untagged.at(-1), 'parent CI   unavailable');
  const bare = { ...agreed, branch: null, head: null, changed: null, version: null, tags: [], pulls: null, pipeline: null };
  assert.deepEqual(describe({ repositories: [bare], parentRun: RUN }).slice(1, 7), [
    '  checkout  not checked out: run "git submodule update --init"',
    '  pointer   aaaaaaa committed',
    '  manifest  no version',
    '  tags      none',
    '  pulls     unavailable',
    '  pipeline  unavailable',
  ]);
});
