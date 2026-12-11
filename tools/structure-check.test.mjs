// Tests for the structure check. Run: node --test tools/structure-check.test.mjs
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { checkStructure, hasFileIn, tagCommitIn, withCheckedOut } from './structure-check.mjs';

const STANDARD = `# Repository layout standard

## Projects

| Project | Directory | Language |
| --- | --- | --- |
| \`collaboration\` | \`services/collaboration\` | Node/TypeScript |
| \`projects\` | \`services/projects\` | Go |
| \`edge\` | \`platform/edge\` | APISIX configuration |
| \`workers\` | \`platform/workers\` | Go |
| \`libs-service\` | \`libs/service\` | Go |
| \`authoring\` | \`apps/authoring\` | TypeScript |
| \`contracts\` | \`contracts\` | OpenAPI and Protobuf |

## Naming convention

### Nx

| Target | What it does | Projects |
| --- | --- | --- |
| \`lint\` | Runs the static checks | All |
| \`test\` | Runs the unit tests | All except \`contracts\` |
| \`image\` | Builds the container image | The deployables |

## Structure check
`;

const deployable = (name, dependencies = ['contracts']) => JSON.stringify({ name, implicitDependencies: dependencies });
const manifest = (lines, contracts = 'null') =>
  ['productVersion: 0.0.0', `contracts: ${contracts}`, 'deployables:', ...lines, ''].join('\n');
const MANIFEST_LINES = {
  authoring: '  authoring: {version: null, digest: null}',
  collaboration: '  collaboration: {version: null, digest: null}',
  edge: '  edge: {version: null, digest: null}',
  projects: '  projects: {version: null, digest: null}',
  workers: '  workers: {version: null, digest: null, sandboxes: {}}',
};
const manifestWith = (changes, contracts) =>
  manifest(Object.values({ ...MANIFEST_LINES, ...changes }).filter(Boolean), contracts);
const GO_MOD = 'module github.com/example/contelys-cloud-projects\n\ngo 1.27\n';
const ATTRIBUTES = '* text=auto eol=lf\n';
const PIPELINE_FILE = '.github/workflows/pipeline.yml';
const PIPELINE = 'name: pipeline\n';
const submodule = (dir, name) => `[submodule "${dir}"]\n\tpath = ${dir}\n\turl = ../contelys-cloud-${name}.git\n`;
const GITMODULES = {
  authoring: submodule('apps/authoring', 'authoring'),
  collaboration: submodule('services/collaboration', 'collaboration'),
  contracts: submodule('contracts', 'contracts'),
  edge: submodule('platform/edge', 'edge'),
  library: submodule('libs/service', 'libs-service'),
  projects: submodule('services/projects', 'projects'),
  workers: submodule('platform/workers', 'workers'),
};
const gitmodulesWith = (changes) => Object.values({ ...GITMODULES, ...changes }).filter(Boolean).join('');

// A small tree that satisfies every statement. A test changes one thing in it.
const BASE = {
  'docs/LAYOUT.md': STANDARD,
  'package.json': JSON.stringify({ name: 'contelys-cloud', private: true, devDependencies: { nx: '24.0.6' } }),
  'nx.json': JSON.stringify({ defaultBase: 'main', targetDefaults: { lint: { cache: true } } }),
  'version-manifest.yaml': manifestWith({}),
  '.gitmodules': gitmodulesWith({}),
  'services/collaboration/project.json': deployable('collaboration'),
  'services/projects/project.json': deployable('projects'),
  'platform/edge/project.json': deployable('edge'),
  'platform/workers/project.json': deployable('workers'),
  'apps/authoring/project.json': deployable('authoring'),
  'libs/service/project.json': JSON.stringify({ name: 'libs-service' }),
  'contracts/project.json': JSON.stringify({ name: 'contracts' }),
  'services/collaboration/.gitattributes': ATTRIBUTES,
  'services/projects/.gitattributes': ATTRIBUTES,
  'platform/edge/.gitattributes': ATTRIBUTES,
  'platform/workers/.gitattributes': ATTRIBUTES,
  'apps/authoring/.gitattributes': ATTRIBUTES,
  'libs/service/.gitattributes': ATTRIBUTES,
  'contracts/.gitattributes': ATTRIBUTES,
  [`services/collaboration/${PIPELINE_FILE}`]: PIPELINE,
  [`services/projects/${PIPELINE_FILE}`]: PIPELINE,
  [`platform/edge/${PIPELINE_FILE}`]: PIPELINE,
  [`platform/workers/${PIPELINE_FILE}`]: PIPELINE,
  [`apps/authoring/${PIPELINE_FILE}`]: PIPELINE,
  [`libs/service/${PIPELINE_FILE}`]: PIPELINE,
  [`contracts/${PIPELINE_FILE}`]: PIPELINE,
  CODEOWNERS: [
    '# shared paths of the parent repository',
    '/deploy/ @example/platform',
    '',
  ].join('\n'),
};

// Writes BASE with the changes applied and checks it, and returns the failures and the pending
// findings. A change of null leaves the file out, and a path that ends in a slash makes an empty
// directory.
function run(t, changes = {}, git = {}) {
  const root = mkdtempSync(path.join(tmpdir(), 'structure-check-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  for (const [relative, content] of Object.entries({ ...BASE, ...changes })) {
    if (content === null) continue;
    if (relative.endsWith('/')) {
      mkdirSync(path.join(root, relative), { recursive: true });
      continue;
    }
    mkdirSync(path.dirname(path.join(root, relative)), { recursive: true });
    writeFileSync(path.join(root, relative), content);
  }
  // By default the commit that a pointer names holds what the directory holds.
  const hasFileAt = (dir, commit, file) => existsSync(path.join(root, dir, file));
  return checkStructure(root, { trackedFiles: [], pointers: {}, tagCommit: () => null, hasFileAt, ...git });
}

// The failures alone.
const check = (t, changes, git) => run(t, changes, git).failures;

// The changes that leave out every file that BASE holds in a sub-repository's directory.
const withoutFilesOf = (dir) => ({
  [`${dir}/project.json`]: null,
  [`${dir}/.gitattributes`]: null,
  [`${dir}/${PIPELINE_FILE}`]: null,
});

test('a tree that follows the standard passes', (t) => {
  assert.deepEqual(check(t), []);
});

test('1: a directory that the table does not list fails', (t) => {
  assert.deepEqual(check(t, { 'services/billing/project.json': deployable('billing') }), [
    '1. services/billing/ is not a deployable in the "Projects" table of docs/LAYOUT.md',
  ]);
});

test('1: a deployable that .gitmodules lists but that has no directory fails', (t) => {
  const failures = check(t, withoutFilesOf('platform/edge'));
  assert.ok(failures.includes('1. platform/edge/ is in the "Projects" table of docs/LAYOUT.md but does not exist'));
});

test('1, 2: a project that is neither committed nor mounted waits in statement 10', (t) => {
  const result = run(t, {
    ...withoutFilesOf('platform/workers'),
    ...withoutFilesOf('libs/service'),
    '.gitmodules': gitmodulesWith({ workers: null, library: null }),
  });
  assert.deepEqual(result, {
    failures: [],
    pending: ['10. .gitmodules has no entry for platform/workers', '10. .gitmodules has no entry for libs/service'],
  });
});

test('1: a manifest that misses a deployable or lists an unknown one fails', (t) => {
  const changed = manifestWith({ edge: null, ghost: '  ghost: {version: null, digest: null}' });
  assert.deepEqual(check(t, { 'version-manifest.yaml': changed }), [
    '1. version-manifest.yaml lists ghost, which is not a deployable',
    '1. version-manifest.yaml does not list edge',
  ]);
});

test('1: a manifest line in another form fails', (t) => {
  const failures = check(t, { 'version-manifest.yaml': manifestWith({ edge: '  edge:' }) });
  assert.match(failures[0], /^1\. version-manifest\.yaml:6 cannot be read: /);
});

test('1: a manifest without a line for the contracts fails', (t) => {
  const without = manifestWith({}).replace('contracts: null\n', '');
  assert.deepEqual(check(t, { 'version-manifest.yaml': without }), ['1. version-manifest.yaml has no "contracts:" line']);
});

test('1: a manifest line with extra fields passes', (t) => {
  const line = '  edge: {version: null, digest: null, routes: "sha256:abc", extra: {a: b}}';
  assert.deepEqual(check(t, { 'version-manifest.yaml': manifestWith({ edge: line }) }), []);
});

const DIGEST = `sha256:${'0'.repeat(64)}`;
const withInfrastructure = (...lines) => `${manifestWith({})}infrastructure:\n${lines.join('\n')}\n`;

test('1: the infrastructure products of a manifest are no deployables', (t) => {
  const pinned = withInfrastructure(
    `  keycloak: {image: quay.io/keycloak/keycloak, version: 26.8.2, digest: ${DIGEST}}`,
    `  postgres: {image: docker.io/library/postgres, version: 18-alpine, digest: "${DIGEST}"}`,
  );
  assert.deepEqual(check(t, { 'version-manifest.yaml': pinned }), []);
});

test('1: an infrastructure product without its image, version or digest fails', (t) => {
  const failures = check(t, {
    'version-manifest.yaml': withInfrastructure(
      `  kafka: {version: 4.4.0, digest: ${DIGEST}}`,
      '  keycloak: {image: quay.io/keycloak/keycloak, version: 26.8.2, digest: null}',
      `  mailpit: {image: docker.io/axllent/mailpit, version: null, digest: ${DIGEST}}`,
      `  mailpit: {image: docker.io/axllent/mailpit, version: v1.34.1, digest: ${DIGEST}}`,
    ),
  });
  assert.deepEqual(failures, [
    '1. version-manifest.yaml:10 cannot be read: kafka has no image',
    '1. version-manifest.yaml:11 cannot be read: keycloak has no digest of the form sha256:<64 hexadecimal digits>',
    '1. version-manifest.yaml:12 cannot be read: mailpit has no version',
    '1. version-manifest.yaml:13 cannot be read: mailpit is listed twice',
  ]);
});

test('2: a project directory without project.json fails', (t) => {
  const changes = { 'platform/edge/project.json': null, 'platform/edge/apisix.yaml': '' };
  assert.deepEqual(check(t, changes), ['2. platform/edge/project.json does not exist']);
});

test('2: a submodule that is not checked out is named as such', (t) => {
  const changes = { ...withoutFilesOf('platform/edge'), 'platform/edge/': '' };
  assert.deepEqual(check(t, changes), [
    '2. platform/edge/ is a submodule that is not checked out: run "git submodule update --init"',
  ]);
});

test('2: a project.json with a name outside the convention fails', (t) => {
  assert.deepEqual(check(t, { 'libs/service/project.json': JSON.stringify({ name: 'service' }) }), [
    '2. libs/service/project.json has the name "service" instead of "libs-service"',
  ]);
});

test('3: a Go deployable with a version needs a Dockerfile, go.mod and go.sum', (t) => {
  const versioned = manifestWith({ projects: '  projects: {version: v1.0.0, digest: "sha256:abc"}' });
  const git = { pointers: { 'services/projects': 'c0ffee' }, tagCommit: () => 'c0ffee' };
  assert.deepEqual(check(t, { 'version-manifest.yaml': versioned }, git), [
    '3. projects has the version v1.0.0 but services/projects/Dockerfile does not exist',
    '3. projects has the version v1.0.0 but services/projects/go.mod does not exist',
    '3. projects has the version v1.0.0 but services/projects/go.sum does not exist',
  ]);
  const files = { 'services/projects/Dockerfile': '', 'services/projects/go.mod': GO_MOD, 'services/projects/go.sum': '' };
  assert.deepEqual(check(t, { 'version-manifest.yaml': versioned, ...files }, git), []);
});

test('3: a Node deployable with a version needs package.json and package-lock.json', (t) => {
  const versioned = manifestWith({ collaboration: '  collaboration: {version: v0.1.0, digest: "sha256:abc"}' });
  const files = { 'services/collaboration/Dockerfile': '', 'services/collaboration/package.json': '{}' };
  const git = { pointers: { 'services/collaboration': 'c0ffee' }, tagCommit: () => 'c0ffee' };
  assert.deepEqual(check(t, { 'version-manifest.yaml': versioned, ...files }, git), [
    '3. collaboration has the version v0.1.0 but services/collaboration/package-lock.json does not exist',
  ]);
});

test('4: a deployable that does not depend on contracts fails', (t) => {
  assert.deepEqual(check(t, { 'services/projects/project.json': deployable('projects', []) }), [
    '4. services/projects/project.json does not list contracts in implicitDependencies',
  ]);
});

test('4: a deployable that depends on another deployable or on libs-service fails', (t) => {
  const changed = deployable('projects', ['contracts', 'workers', 'libs-service']);
  assert.deepEqual(check(t, { 'services/projects/project.json': changed }), [
    '4. services/projects/project.json lists workers in implicitDependencies',
    '4. services/projects/project.json lists libs-service in implicitDependencies',
  ]);
});

test('5: a replace directive that points at a local path fails', (t) => {
  const single = `${GO_MOD}\nreplace github.com/example/contelys-cloud/libs/service => ../../libs/service\n`;
  assert.deepEqual(check(t, { 'services/projects/go.mod': single }), [
    '5. services/projects/go.mod replaces a module with the local path ../../libs/service',
  ]);
  const block = `${GO_MOD}\nreplace (\n\texample.com/a v1.0.0 => /opt/a // local\n\texample.com/b => example.com/c v1.2.0\n)\n`;
  assert.deepEqual(check(t, { 'libs/service/go.mod': block }), [
    '5. libs/service/go.mod replaces a module with the local path /opt/a',
  ]);
});

test("5: a deployable that requires another deployable's module fails", (t) => {
  const allowed = '\tgithub.com/example/contelys-cloud/libs/service v1.2.0\n\tgithub.com/example/contelys-cloud-contracts v1.0.0\n';
  const changed = `${GO_MOD}\nrequire (\n${allowed}\tgithub.com/example/contelys-cloud-workers/v2 v2.0.1\n)\n`;
  assert.deepEqual(check(t, { 'services/projects/go.mod': changed }), [
    '5. services/projects/go.mod requires github.com/example/contelys-cloud-workers/v2, the module of workers',
  ]);
});

test('6: a tracked go.work or go.work.sum file fails, and .gitmodules does not', (t) => {
  const git = { trackedFiles: ['.gitmodules', 'services/projects/go.work', 'go.work.sum', 'docs/LAYOUT.md'] };
  assert.deepEqual(check(t, {}, git), ['6. services/projects/go.work is tracked', '6. go.work.sum is tracked']);
});

test("6: a go.work file in the commit of a sub-repository's pointer fails", (t) => {
  const git = { pointers: { 'services/projects': 'abc123' } };
  assert.deepEqual(check(t, { 'services/projects/go.work': 'go 1.27\n' }, git), [
    '6. services/projects/go.work is tracked in abc123, the commit that the submodule pointer of services/projects names',
  ]);
});

test('7: a version needs a submodule pointer at the commit its tag names', (t) => {
  const versioned = manifestWith({ edge: '  edge: {version: v1.0.0, digest: "sha256:abc"}' });
  const changes = { 'version-manifest.yaml': versioned, 'platform/edge/Dockerfile': '' };
  const tagCommit = (dir, tag) => (dir === 'platform/edge' && tag === 'v1.0.0' ? 'aaa111' : null);
  assert.deepEqual(check(t, changes), ['7. edge has the version v1.0.0 but platform/edge is not a submodule']);
  assert.deepEqual(check(t, changes, { pointers: { 'platform/edge': 'aaa111' } }), [
    '7. edge has the version v1.0.0 but its sub-repository has no tag v1.0.0: fetch its tags with ' +
      '"git -C platform/edge fetch --tags", or write a version that is tagged',
  ]);
  assert.deepEqual(check(t, changes, { pointers: { 'platform/edge': 'bbb222' }, tagCommit }), [
    '7. edge has the version v1.0.0, whose tag names aaa111, but its submodule pointer is bbb222: point it ' +
      'at the tag with "git -C platform/edge switch --detach v1.0.0" and stage platform/edge, or release ' +
      'a new version and write it into version-manifest.yaml',
  ]);
  assert.deepEqual(check(t, changes, { pointers: { 'platform/edge': 'aaa111' }, tagCommit }), []);
});

test('7: the version of the contracts needs its pointer at the commit its tag names', (t) => {
  const changes = { 'version-manifest.yaml': manifestWith({}, 'v1.3.0') };
  const tagCommit = (dir, tag) => (dir === 'contracts' && tag === 'v1.3.0' ? 'ccc333' : null);
  assert.deepEqual(check(t, changes), ['7. contracts has the version v1.3.0 but contracts is not a submodule']);
  assert.deepEqual(check(t, changes, { pointers: { contracts: 'ddd444' }, tagCommit }), [
    '7. contracts has the version v1.3.0, whose tag names ccc333, but its submodule pointer is ddd444: point it ' +
      'at the tag with "git -C contracts switch --detach v1.3.0" and stage contracts, or release ' +
      'a new version and write it into version-manifest.yaml',
  ]);
  assert.deepEqual(check(t, changes, { pointers: { contracts: 'ccc333' }, tagCommit }), []);
});

test('8: a missing CODEOWNERS file waits for the owner and does not fail', (t) => {
  assert.deepEqual(run(t, { CODEOWNERS: null }), {
    failures: [],
    pending: ['8. CODEOWNERS does not exist, so no path of the parent repository has an owning team'],
  });
});

test('8: a project directory of the parent repository without an owner fails', (t) => {
  // Every project of the table is a sub-repository, so the test adds one that the parent holds.
  const standard = STANDARD.replace('| `contracts` |', '| `tools-sample` | `tools/sample` | Go |\n| `contracts` |');
  const changes = { 'docs/LAYOUT.md': standard, 'tools/sample/project.json': JSON.stringify({ name: 'tools-sample' }) };
  const unowned = ['8. tools/sample/ is not matched by a pattern with an owner in CODEOWNERS'];
  assert.deepEqual(check(t, changes), unowned);
  const owned = `${BASE.CODEOWNERS}/tools/ @example/platform\n`;
  assert.deepEqual(check(t, { ...changes, CODEOWNERS: owned }), []);
  assert.deepEqual(check(t, { ...changes, CODEOWNERS: `${owned}/tools/sample/\n` }), unowned);
});

test("8: a sub-repository's directory with an owner fails", (t) => {
  const owned = `${BASE.CODEOWNERS}/services/projects/ @example/projects\n/platform/ @example/platform\n/libs/ @example/platform\n/contracts/ @example/platform\n`;
  const reason = 'has an owner in CODEOWNERS, but a sub-repository is owned in its own repository';
  assert.deepEqual(check(t, { CODEOWNERS: owned }), [
    `8. services/projects/ ${reason}`,
    `8. platform/edge/ ${reason}`,
    `8. platform/workers/ ${reason}`,
    `8. libs/service/ ${reason}`,
    `8. contracts/ ${reason}`,
  ]);
});

test('8: a pattern for everything is allowed when later lines take the sub-repositories out', (t) => {
  const everything = '* @example/platform\n';
  assert.equal(check(t, { CODEOWNERS: everything }).length, 7);
  assert.deepEqual(check(t, { CODEOWNERS: `${everything}/services/\n/platform/\n/apps/\n/libs/service/\n/contracts/\n` }), []);
});

test('9: a sandbox directory needs a Dockerfile and an entry in the manifest', (t) => {
  assert.deepEqual(check(t, { 'platform/workers/sandboxes/image/README.md': '' }), [
    '9. platform/workers/sandboxes/image/Dockerfile does not exist',
    '9. version-manifest.yaml does not list the sandbox image of the worker class image',
  ]);
  const listed = manifestWith({ workers: '  workers: {version: null, digest: null, sandboxes: {image: null}}' });
  const changes = { 'platform/workers/sandboxes/image/Dockerfile': '', 'version-manifest.yaml': listed };
  assert.deepEqual(check(t, changes), []);
});

test('10: a missing .gitmodules file fails', (t) => {
  assert.deepEqual(check(t, { '.gitmodules': null }), [
    '10. .gitmodules does not exist, so nothing is a submodule',
  ]);
});

test('10: .gitmodules lists exactly the sub-repositories, each with its relative address', (t) => {
  const absolute = submodule('services/projects', 'projects').replace('../', 'https://example.test/');
  const changed = gitmodulesWith({ edge: null, projects: absolute, ansible: submodule('deploy/ansible', 'ansible') });
  assert.deepEqual(run(t, { '.gitmodules': changed }), {
    failures: [
      '10. .gitmodules gives services/projects the address https://example.test/contelys-cloud-projects.git instead of ../contelys-cloud-projects.git',
      '10. .gitmodules lists deploy/ansible, which is not a sub-repository',
    ],
    pending: ['10. .gitmodules has no entry for platform/edge'],
  });
});

test('10: a deployable without an entry fails when it is committed or has a submodule pointer', (t) => {
  const changes = { '.gitmodules': gitmodulesWith({ edge: null }) };
  const missing = '10. .gitmodules has no entry for platform/edge';
  assert.ok(check(t, changes, { committed: ['platform/edge'] }).includes(missing));
  assert.ok(check(t, changes, { pointers: { 'platform/edge': 'eee555' } }).includes(missing));
});

test('10: the shared service library committed in the parent repository fails', (t) => {
  const changes = { '.gitmodules': gitmodulesWith({ library: null }), 'libs/service/.gitattributes': null };
  assert.deepEqual(check(t, changes, { committed: ['libs/service'] }), ['10. .gitmodules has no entry for libs/service']);
});

test('11: a sub-repository without the line-ending rule in its .gitattributes fails', (t) => {
  const changes = { 'contracts/.gitattributes': null, 'platform/edge/.gitattributes': '*.png binary\n' };
  assert.deepEqual(check(t, changes), [
    '11. contracts/.gitattributes does not contain the line "* text=auto eol=lf"',
    '11. platform/edge/.gitattributes does not contain the line "* text=auto eol=lf"',
  ]);
});

test('11: a directory that .gitmodules does not list needs no .gitattributes', (t) => {
  const changes = { '.gitmodules': gitmodulesWith({ edge: null }), 'platform/edge/.gitattributes': null };
  assert.deepEqual(run(t, changes), { failures: [], pending: ['10. .gitmodules has no entry for platform/edge'] });
});

test('12: a sub-repository without its pipeline fails', (t) => {
  const changes = { [`contracts/${PIPELINE_FILE}`]: null, [`platform/edge/${PIPELINE_FILE}`]: null };
  assert.deepEqual(check(t, changes), [
    '12. contracts/.github/workflows/pipeline.yml does not exist',
    '12. platform/edge/.github/workflows/pipeline.yml does not exist',
  ]);
});

test('12: the commit that a pointer names is judged, not the checkout', (t) => {
  const pointers = { contracts: 'ccc333', 'platform/edge': 'eee555' };
  // Statements 6 and 14 ask the same commits for the files that they forbid.
  const hasFileAt = (dir, commit, file) => {
    if (dir === 'platform/edge') return null;
    if (file !== PIPELINE_FILE) return false;
    return commit === 'ccc333' ? false : true;
  };
  assert.deepEqual(check(t, {}, { pointers, hasFileAt }), [
    '12. contracts/.github/workflows/pipeline.yml is not in ccc333, the commit that the submodule pointer of contracts ' +
      'names: commit the pipeline in contracts, then point the submodule at that commit and stage contracts',
    '12. the submodule pointer of platform/edge names eee555, which its sub-repository does not have: fetch it ' +
      'with "git -C platform/edge fetch"',
  ]);
  const removed = { [`contracts/${PIPELINE_FILE}`]: null };
  const inCommit = (dir, commit, file) => file === PIPELINE_FILE;
  assert.deepEqual(check(t, removed, { pointers: { contracts: 'ccc333' }, hasFileAt: inCommit }), []);
});

test('12: a directory that .gitmodules does not list needs no pipeline', (t) => {
  const changes = {
    '.gitmodules': gitmodulesWith({ edge: null }),
    'platform/edge/.gitattributes': null,
    [`platform/edge/${PIPELINE_FILE}`]: null,
  };
  assert.deepEqual(run(t, changes), { failures: [], pending: ['10. .gitmodules has no entry for platform/edge'] });
});

test('10: a sub-repository with submodules of its own fails', (t) => {
  assert.deepEqual(check(t, { 'services/projects/.gitmodules': '' }), [
    '10. services/projects/.gitmodules exists, but a sub-repository has no submodules of its own',
  ]);
});

test('9: a sandbox entry without a directory, or no sandboxes mapping, fails', (t) => {
  const extra = manifestWith({ workers: '  workers: {version: null, digest: null, sandboxes: {video: "sha256:abc"}}' });
  assert.deepEqual(check(t, { 'version-manifest.yaml': extra }), [
    '9. version-manifest.yaml lists the worker class video, but platform/workers/sandboxes/video/ does not exist',
  ]);
  const missing = manifestWith({ workers: '  workers: {version: null, digest: null}' });
  assert.deepEqual(check(t, { 'version-manifest.yaml': missing }), [
    '9. the line of workers in version-manifest.yaml has no sandboxes mapping',
  ]);
});

const withTargets = (targets) => ({ 'services/projects/project.json': JSON.stringify({ name: 'projects', implicitDependencies: ['contracts'], targets }) });

test('13: targets with fixed names and explicit commands pass, and so does a project without targets', (t) => {
  const targets = { lint: { command: 'go vet ./...' }, image: { command: 'docker build .', options: { cwd: '{projectRoot}' }, dependsOn: ['lint'] } };
  assert.deepEqual(check(t, withTargets(targets)), []);
  assert.deepEqual(check(t, withTargets({})), []);
});

test('13: a target under another name fails, each one named', (t) => {
  const targets = { lint: { command: 'go vet ./...' }, e2e: { command: 'go test ./e2e' }, Test: { command: 'go test ./...' } };
  assert.deepEqual(check(t, withTargets(targets)), [
    '13. services/projects/project.json has the target "e2e", which is none of lint, test, image',
    '13. services/projects/project.json has the target "Test", which is none of lint, test, image',
  ]);
});

test('13: a target that is not an explicit command fails', (t) => {
  const explicit = '13. services/projects/project.json has the target "lint", which is not an explicit command: give it a "command" and no "executor"';
  assert.deepEqual(check(t, withTargets({ lint: { executor: '@nx-go/nx-go:lint' } })), [explicit]);
  assert.deepEqual(check(t, withTargets({ lint: { executor: 'nx:run-commands', command: 'go vet ./...' } })), [explicit]);
  assert.deepEqual(check(t, withTargets({ lint: {} })), [explicit]);
  assert.deepEqual(check(t, withTargets({ lint: null })), [explicit]);
  assert.deepEqual(check(t, withTargets(['lint'])), ['13. services/projects/project.json has targets that are not a mapping of names']);
});

test('13: a project.json that statement 2 could not read is left to statement 2', (t) => {
  assert.deepEqual(check(t, { 'services/projects/project.json': '{ "targets": { "e2e": ' }), [
    '2. services/projects/project.json is not valid JSON',
  ]);
});

test('13: the names come from the table under "Nx" in the standard', (t) => {
  const standard = STANDARD.replace('| `image` | Builds the container image | The deployables |\n', '');
  assert.deepEqual(check(t, { 'docs/LAYOUT.md': standard, ...withTargets({ image: { command: 'docker build .' } }) }), [
    '13. services/projects/project.json has the target "image", which is none of lint, test',
  ]);
  assert.throws(() => check(t, { 'docs/LAYOUT.md': STANDARD.replace('### Nx', '### Targets') }), {
    message: 'docs/LAYOUT.md has no "### Nx" section',
  });
});

test('14: a tracked document fails, and the standard does not', (t) => {
  const git = { trackedFiles: ['docs/LAYOUT.md', 'docs/DESIGN.md', '.scratch/phase-1/issues/01-first.md', 'deploy/docs/notes.md'] };
  assert.deepEqual(check(t, {}, git), [
    '14. docs/DESIGN.md is tracked, but of the documents only docs/LAYOUT.md is',
    '14. .scratch/phase-1/issues/01-first.md is tracked, but of the documents only docs/LAYOUT.md is',
  ]);
});

test("14: a document directory in the commit of a sub-repository's pointer fails", (t) => {
  const git = { pointers: { 'platform/edge': 'abc123', contracts: 'def456' } };
  const changes = { 'platform/edge/docs/DESIGN.md': '# Design\n', 'contracts/.scratch/x/spec.md': '# Spec\n', 'services/projects/docs/DESIGN.md': '# Design\n' };
  assert.deepEqual(check(t, changes, git), [
    '14. contracts/.scratch/ is tracked in def456, the commit that the submodule pointer of contracts names',
    '14. platform/edge/docs/ is tracked in abc123, the commit that the submodule pointer of platform/edge names',
  ]);
});

test('15: the root depends on Nx alone, at one exact version', (t) => {
  const packageWith = (fields) => ({ 'package.json': JSON.stringify({ name: 'contelys-cloud', private: true, ...fields }) });
  assert.deepEqual(check(t, packageWith({ devDependencies: { nx: '^24.0.6' } })), [
    '15. package.json gives nx the version "^24.0.6" instead of one exact version',
  ]);
  assert.deepEqual(check(t, packageWith({ devDependencies: { nx: '24.0.6', '@nx/js': '24.0.6' }, dependencies: { yaml: '2.8.0' } })), [
    '15. package.json depends on yaml, but Nx is the only dependency of the root',
    '15. package.json depends on @nx/js, but Nx is the only dependency of the root',
  ]);
  assert.deepEqual(check(t, packageWith({})), ['15. package.json does not depend on nx']);
  assert.deepEqual(check(t, { 'package.json': null }), ['15. package.json does not exist']);
  assert.deepEqual(check(t, { 'package.json': '{' }), ['15. package.json is not valid JSON']);
});

test('15: nx.json configures no plugin and no generator', (t) => {
  assert.deepEqual(check(t, { 'nx.json': JSON.stringify({ plugins: ['@nx-go/nx-go'], generators: { '@nx/js:lib': {} } }) }), [
    '15. nx.json configures plugins, but every target is an explicit command',
    '15. nx.json configures generators, but every target is an explicit command',
  ]);
  assert.deepEqual(check(t, { 'nx.json': JSON.stringify({ plugins: [], generators: {} }) }), []);
  assert.deepEqual(check(t, { 'nx.json': null }), ['15. nx.json does not exist']);
});

test('15: an instruction file with the block of nx configure-ai-agents fails', (t) => {
  const block = '# Rules\n\n<!-- nx configuration start-->\n# General Guidelines for working with Nx\n<!-- nx configuration end-->\n';
  assert.deepEqual(check(t, { 'CLAUDE.md': block, 'AGENTS.md': '# Rules\n\nNo Nx block here.\n' }), [
    '15. CLAUDE.md carries the block that "nx configure-ai-agents" writes, which the standard overrides: remove it',
  ]);
});

test('--checked-out: a named directory takes the commit checked out in it, the others keep the index', () => {
  const staged = { 'platform/edge': 'aaa111', contracts: 'ccc333' };
  const headOf = (dir) => ({ 'platform/edge': 'bbb222', contracts: 'ddd444' })[dir];
  assert.deepEqual(withCheckedOut(staged, ['platform/edge/'], headOf), { 'platform/edge': 'bbb222', contracts: 'ccc333' });
  assert.deepEqual(staged, { 'platform/edge': 'aaa111', contracts: 'ccc333' });
  assert.throws(() => withCheckedOut(staged, ['platform/egde'], headOf), {
    message: 'platform/egde has no submodule pointer in the index',
  });
});

test("7, 12: a sub-repository is read on its own when Git's variables of a hook name the parent", (t) => {
  const parent = mkdtempSync(path.join(tmpdir(), 'structure-check-hook-'));
  t.after(() => rmSync(parent, { recursive: true, force: true }));
  const sub = path.join(parent, 'platform/edge');
  mkdirSync(sub, { recursive: true });
  const run = (cwd, ...args) =>
    execFileSync('git', ['-c', 'user.name=test', '-c', 'user.email=test@example.com', '-c', 'commit.gpgsign=false', ...args], {
      cwd,
      encoding: 'utf8',
    }).trim();
  run(parent, 'init', '--quiet');
  run(sub, 'init', '--quiet');
  writeFileSync(path.join(sub, 'Dockerfile'), 'FROM scratch\n');
  run(sub, 'add', 'Dockerfile');
  run(sub, 'commit', '--quiet', '-m', 'first');
  run(sub, 'tag', 'v1.0.0');
  const commit = run(sub, 'rev-parse', 'HEAD');

  // As Git sets them for a hook in a linked worktree, where GIT_DIR is an absolute path.
  const saved = { GIT_DIR: process.env.GIT_DIR, GIT_INDEX_FILE: process.env.GIT_INDEX_FILE };
  t.after(() => {
    for (const [name, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
  });
  process.env.GIT_DIR = path.join(parent, '.git');
  process.env.GIT_INDEX_FILE = path.join(parent, '.git/index');

  assert.equal(tagCommitIn(parent, 'platform/edge', 'v1.0.0'), commit);
  assert.equal(hasFileIn(parent, 'platform/edge', commit, 'Dockerfile'), true);
  assert.equal(hasFileIn(parent, 'platform/edge', commit, 'go.mod'), false);
});
