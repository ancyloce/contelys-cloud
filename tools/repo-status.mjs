// Prints the state of the parent repository's sub-repositories from Git and GitHub, the record
// that documents leave to it: node tools/repo-status.mjs
// For each directory that .gitmodules lists: the checkout, the parent's pointer, the manifest's
// version and the commit that its tag names, the latest version tags, the open pull requests and
// the last run of the pipeline on main. Then the last run of the parent's CI on main. It writes
// nothing. Without GitHub (no gh, no login, no network) those lines say "unavailable".
import { execFile } from 'node:child_process';
import { existsSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { readGitmodules, readManifest, readProjects } from './structure-check.mjs';

const exec = promisify(execFile);
const VERSION_TAG = /^v\d+\.\d+\.\d+$/;
const short = (commit) => (commit ? commit.slice(0, 7) : 'none');

// The trimmed output of a command, or null when it fails.
async function output(command, args, cwd) {
  try {
    const { stdout } = await exec(command, args, { cwd, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
    return stdout.trim();
  } catch {
    return null;
  }
}

// The owner/name of the GitHub repository that a remote address names, or null.
const githubName = (url) => url?.match(/github\.com[:/](.+?)(?:\.git)?$/)?.[1] ?? null;

async function lastRun(name) {
  if (!name) return null;
  const args = ['run', 'list', '-R', name, '--branch', 'main', '--limit', '1', '--json', 'databaseId,headSha,status,conclusion'];
  const runs = await output('gh', args);
  return runs === null ? null : (JSON.parse(runs)[0] ?? { none: true });
}

async function openPulls(name) {
  if (!name) return null;
  const pulls = await output('gh', ['pr', 'list', '-R', name, '--state', 'open', '--json', 'number,headRefName']);
  return pulls === null ? null : JSON.parse(pulls);
}

// The state of one sub-repository mounted at dir, with the version that the manifest gives it.
async function gatherOne(root, dir, version) {
  const cwd = path.join(root, dir);
  // A directory that is not checked out has no .git, and git there would answer for the parent.
  const checkedOut = existsSync(path.join(cwd, '.git'));
  const git = async (...args) => (checkedOut ? output('git', args, cwd) : null);
  const pointerIn = async (...args) => (await output('git', [...args, '--', dir], root))?.match(/\b([0-9a-f]{40})\b/)?.[1] ?? null;
  // An annotated tag's own object is not the commit, so each tag is peeled.
  const tagFormat = '--format=%(refname:short) %(if)%(*objectname)%(then)%(*objectname)%(else)%(objectname)%(end)';
  const [branch, head, changes, committed, staged, tagList, url] = await Promise.all([
    git('rev-parse', '--abbrev-ref', 'HEAD'),
    git('rev-parse', 'HEAD'),
    git('status', '--porcelain'),
    pointerIn('ls-tree', 'HEAD'),
    pointerIn('ls-files', '--stage'),
    git('tag', '--list', 'v*', '--sort=-v:refname', tagFormat),
    git('remote', 'get-url', 'origin'),
  ]);
  const tags = (tagList ?? '')
    .split('\n')
    .map((line) => line.split(' '))
    .filter(([tag, commit]) => VERSION_TAG.test(tag) && commit)
    .map(([tag, commit]) => ({ tag, commit }));
  const name = githubName(url);
  const [pulls, pipeline] = await Promise.all([openPulls(name), lastRun(name)]);
  return {
    dir,
    branch,
    head,
    changed: changes === null ? null : changes.split('\n').filter(Boolean).length,
    committed,
    staged,
    version,
    tags,
    pulls,
    pipeline,
  };
}

// The state of every sub-repository and the last run of the parent's CI.
export async function gather(root) {
  const projects = readProjects(root);
  const manifest = readManifest(root);
  const versionOf = (dir) => {
    const project = projects.find((candidate) => candidate.dir === dir);
    if (!project) return null;
    return project.name === 'contracts' ? manifest.contracts : (manifest.entries.get(project.name)?.version ?? null);
  };
  const dirs = (readGitmodules(root) ?? []).map((entry) => entry.path).filter(Boolean);
  const [repositories, parentRun] = await Promise.all([
    Promise.all(dirs.map((dir) => gatherOne(root, dir, versionOf(dir)))),
    output('git', ['remote', 'get-url', 'origin'], root).then((url) => lastRun(githubName(url))),
  ]);
  return { repositories, parentRun };
}

function describeRun(run) {
  if (run === null) return 'unavailable';
  if (run.none) return 'no run on main';
  const result = run.status === 'completed' ? run.conclusion : run.status;
  return `${result} on main at ${short(run.headSha)} (run ${run.databaseId})`;
}

// The lines that describe the gathered state, with a note wherever the pointer, the checkout and
// the manifest disagree.
export function describe({ repositories, parentRun }) {
  const lines = [];
  for (const state of repositories) {
    lines.push(state.dir);
    if (!state.head) {
      lines.push('  checkout  not checked out: run "git submodule update --init"');
    } else {
      const where = state.branch === 'HEAD' ? 'detached' : state.branch;
      const changed = state.changed === 0 ? 'clean' : `${state.changed} changed file${state.changed === 1 ? '' : 's'}`;
      lines.push(`  checkout  ${where} at ${short(state.head)}, ${changed}`);
    }
    const pointer = [`${short(state.committed)} committed`];
    if (state.staged && state.staged !== state.committed) pointer.push(`${short(state.staged)} staged`);
    if (state.head && state.head !== (state.staged ?? state.committed)) pointer.push('the checkout is elsewhere');
    lines.push(`  pointer   ${pointer.join(', ')}`);
    if (state.version) {
      const tagged = state.tags.find(({ tag }) => tag === state.version)?.commit;
      const pointed = state.staged ?? state.committed;
      let verdict = 'the pointer matches';
      if (!tagged) verdict = 'no such tag here: fetch the tags';
      else if (tagged !== pointed) verdict = 'the pointer is elsewhere, which the structure check refuses (statement 7)';
      lines.push(`  manifest  ${state.version}, whose tag names ${short(tagged)}: ${verdict}`);
    } else {
      lines.push('  manifest  no version');
    }
    const latest = state.tags.slice(0, 2).map(({ tag, commit }) => `${tag} ${short(commit)}`);
    lines.push(`  tags      ${latest.length > 0 ? latest.join(', ') : 'none'}`);
    const pulls = state.pulls === null ? 'unavailable' : state.pulls.map((pull) => `#${pull.number} ${pull.headRefName}`).join(', ');
    lines.push(`  pulls     ${pulls || 'none open'}`);
    lines.push(`  pipeline  ${describeRun(state.pipeline)}`);
  }
  lines.push(`parent CI   ${describeRun(parentRun)}`);
  return lines;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  console.log(describe(await gather(root)).join('\n'));
}
