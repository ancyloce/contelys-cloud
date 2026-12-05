// Stages files of this repository in a directory outside it, where a background session may edit
// them, and copies them back without overwriting what changed in the checkout meanwhile. Documents
// stay out of Git, so the checkout and its backup are their only copies (CLAUDE.md, "Repository
// rules"; .scratch/delivery-process/environment-tools.md, section 01).
//
//   node tools/docs-stage.mjs stage <stage> <path>...  copies files of the checkout into the stage. A
//                                                      path that does not exist yet is a new file; a
//                                                      path already staged keeps its edits
//   node tools/docs-stage.mjs import <stage> <project> <worktree> <commit>
//                                                      stages the files that a worktree of the
//                                                      project's sub-repository changed or added since
//                                                      <commit>, each with its base from <commit>. Run
//                                                      it again into the same stage after more edits:
//                                                      apply then checks each file against what the
//                                                      last apply copied
//   node tools/docs-stage.mjs status <stage>           what is edited, and what the checkout holds
//   node tools/docs-stage.mjs check <stage>            the document check of every edited Markdown file
//   node tools/docs-stage.mjs diff <stage>             the unified diff of the edits, for a review
//   node tools/docs-stage.mjs apply <stage> [--dry-run]
//                                                      copies the edits back, or none of them, and
//                                                      backs up the documents that it copied
//
// A path is a path in the repository. The session edits the files under <stage>/files/; <stage>/base/
// keeps each file as it was staged, and <stage>/stage.json the repository and the hash of each base.
// --root <dir> applies a stage to another checkout than the one that staged it.
import { createHash } from 'node:crypto';
import { execFileSync, spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkDocument } from './doc-check.mjs';

const BACKUP = '/root/backup/contelys-cloud';
const USAGE = `usage: node tools/docs-stage.mjs stage <stage> <path>...
       node tools/docs-stage.mjs import <stage> <project> <worktree> <commit>
       node tools/docs-stage.mjs status|check|diff <stage>
       node tools/docs-stage.mjs apply <stage> [--dry-run] [--root <dir>]
`;
// A decision record, a plan and a ticket begin their names with a number that no other one takes.
const NUMBERED = /(?:^|\/)(?:docs\/adr|docs\/plans|\.scratch\/[^/]+\/issues)\/(\d+)-[^/]+$/;

// Refusal is an error of the input that the command line reports without a stack.
class Refusal extends Error {}

const sha256 = (data) => createHash('sha256').update(data).digest('hex');
const hashOf = (file) => (existsSync(file) ? sha256(readFileSync(file)) : null);

function copyInto(from, to) {
  mkdirSync(path.dirname(to), { recursive: true });
  copyFileSync(from, to);
}

function repositoryPath(given) {
  const normal = path.posix.normalize(given.split(path.sep).join('/'));
  if (normal === '.' || normal === '..' || normal.startsWith('../') || path.posix.isAbsolute(normal)) {
    throw new Refusal(`${given} is not a path in the repository`);
  }
  return normal;
}

// A document is a file under a docs/ or .scratch/ directory, at any depth: the files that the backup
// keeps, because Git does not.
const isDocument = (file) => file.split('/').slice(0, -1).some((part) => part === 'docs' || part === '.scratch');

// Stage is the state of one stage directory: its repository and, for each path, the hash of the base
// (null for a new file), where the base came from and, once copied, the hash that the checkout holds.
class Stage {
  constructor(dir, state) {
    this.dir = dir;
    this.root = state.root;
    this.entries = state.entries;
  }

  static open(dir, root) {
    const file = path.join(dir, 'stage.json');
    if (existsSync(file)) return new Stage(dir, JSON.parse(readFileSync(file, 'utf8')));
    if (root === undefined) throw new Refusal(`${dir} holds no stage.json`);
    return new Stage(dir, { root, entries: {} });
  }

  save() {
    mkdirSync(this.dir, { recursive: true });
    const state = { root: this.root, entries: this.entries };
    writeFileSync(path.join(this.dir, 'stage.json'), `${JSON.stringify(state, null, 2)}\n`);
  }

  file(entry) {
    return path.join(this.dir, 'files', entry);
  }

  base(entry) {
    return path.join(this.dir, 'base', entry);
  }

  checkout(entry) {
    return path.join(this.root, entry);
  }

  // The paths whose staged file differs from its base, in order.
  edited() {
    return Object.keys(this.entries)
      .sort()
      .filter((entry) => {
        const staged = hashOf(this.file(entry));
        return staged !== null && staged !== this.entries[entry].base;
      });
  }
}

function stageFiles(stage, paths, out) {
  for (const given of paths) {
    const entry = repositoryPath(given);
    if (stage.entries[entry]) {
      out.write(`already staged ${entry}\n`);
      continue;
    }
    const original = stage.checkout(entry);
    if (existsSync(original)) {
      if (!statSync(original).isFile()) throw new Refusal(`${entry} is not a file`);
      copyInto(original, stage.base(entry));
      copyInto(original, stage.file(entry));
      stage.entries[entry] = { base: hashOf(original), origin: 'checkout' };
      out.write(`staged         ${entry}\n`);
    } else {
      stage.entries[entry] = { base: null, origin: 'checkout' };
      out.write(`staged new     ${entry}, to be written under files/\n`);
    }
  }
  stage.save();
  return 0;
}

// importWorktree stages what a worktree of a sub-repository changed since a commit. The code is
// edited and tested in the worktree, so a second call copies its files again. Git is only read.
function importWorktree(stage, project, worktree, commit, out) {
  const directory = repositoryPath(project);
  const git = (...args) => execFileSync('git', ['-C', worktree, ...args], { encoding: 'utf8' });
  git('rev-parse', '--verify', '--quiet', `${commit}^{commit}`);
  const listed = [
    ...git('diff', '--name-only', commit).split('\n'),
    ...git('ls-files', '--others', '--exclude-standard').split('\n'),
    ...Object.keys(stage.entries)
      .filter((entry) => stage.entries[entry].origin === `${directory}@${commit}`)
      .map((entry) => entry.slice(directory.length + 1)),
  ].filter(Boolean);
  const files = [...new Set(listed)].sort();
  const deleted = files.filter((file) => !existsSync(path.join(worktree, file)));
  if (deleted.length > 0) {
    throw new Refusal(`deleted in the worktree, which apply cannot carry: ${deleted.join(', ')}`);
  }
  for (const file of files) {
    const entry = `${directory}/${file}`;
    if (!stage.entries[entry]) {
      const shown = spawnSync('git', ['-C', worktree, 'cat-file', 'blob', `${commit}:${file}`]);
      const base = shown.status === 0 ? shown.stdout : null;
      if (base !== null) {
        mkdirSync(path.dirname(stage.base(entry)), { recursive: true });
        writeFileSync(stage.base(entry), base);
      }
      stage.entries[entry] = { base: base === null ? null : sha256(base), origin: `${directory}@${commit}` };
    }
    copyInto(path.join(worktree, file), stage.file(entry));
    out.write(`imported ${entry}\n`);
  }
  stage.save();
  return 0;
}

function status(stage, out) {
  for (const entry of Object.keys(stage.entries).sort()) {
    const { base, applied } = stage.entries[entry];
    const staged = hashOf(stage.file(entry));
    const held = hashOf(stage.checkout(entry));
    const edit = staged === null ? 'not written' : staged === base ? 'unchanged' : base === null ? 'new' : 'edited';
    let checkout = 'changed';
    if (staged !== null && held === staged) checkout = 'holds the stage';
    else if (held === (applied ?? base)) checkout = held === null ? 'absent' : 'holds the base';
    out.write(`${edit.padEnd(12)} ${checkout.padEnd(16)} ${entry}\n`);
  }
  return 0;
}

// findings are the document check's findings for every edited Markdown file, at the path it will take.
function findings(stage) {
  const lines = [];
  for (const entry of stage.edited().filter((file) => file.endsWith('.md'))) {
    const text = readFileSync(stage.file(entry), 'utf8');
    for (const finding of checkDocument(text, { file: stage.checkout(entry), root: stage.root })) {
      lines.push(`${entry}:${finding.line}: ${finding.message}`);
    }
  }
  return lines;
}

function diff(stage, out) {
  for (const entry of stage.edited()) {
    const base = stage.entries[entry].base === null ? '/dev/null' : stage.base(entry);
    const result = spawnSync('diff', ['-u', '--label', `a/${entry}`, '--label', `b/${entry}`, base, stage.file(entry)], {
      encoding: 'utf8',
    });
    out.write(result.stdout);
  }
  return 0;
}

// takenNumber names the other file in a new record's, plan's or ticket's directory with its number.
function takenNumber(stage, entry) {
  const match = NUMBERED.exec(entry);
  if (!match) return undefined;
  const directory = path.dirname(stage.checkout(entry));
  if (!existsSync(directory)) return undefined;
  const own = path.basename(entry);
  return readdirSync(directory).find((name) => name !== own && name.startsWith(`${match[1]}-`));
}

// apply copies every edit back, or none: a path whose checkout copy is neither its base nor the
// staged file, a new path that exists, a number that another file took, or a finding of the
// document check stops it before it copies anything.
function apply(stage, { dryRun, backup }, out) {
  const copies = [];
  let conflicts = 0;
  for (const entry of stage.edited()) {
    const state = stage.entries[entry];
    const staged = hashOf(stage.file(entry));
    const held = hashOf(stage.checkout(entry));
    const expected = state.applied ?? state.base;
    let line = `already  ${entry}`;
    if (held !== staged) {
      let reason;
      if (held !== expected) {
        if (expected === null) reason = 'exists in the checkout already';
        else if (held === null) reason = 'deleted in the checkout since it was staged';
        else reason = 'changed in the checkout since it was staged';
      } else if (expected === null) {
        const taken = takenNumber(stage, entry);
        if (taken) reason = `number ${NUMBERED.exec(entry)[1]} is taken by ${taken}`;
      }
      if (reason) {
        conflicts++;
        line = `conflict ${entry}: ${reason}`;
      } else {
        copies.push(entry);
        line = `copy     ${entry}`;
      }
    }
    out.write(`${line}\n`);
  }
  const found = findings(stage);
  for (const finding of found) out.write(`${finding}\n`);
  if (conflicts > 0 || found.length > 0) {
    out.write('nothing copied\n');
    return 1;
  }
  if (dryRun) {
    out.write(`dry run: ${copies.length} file(s) would be copied\n`);
    return 0;
  }
  for (const entry of stage.edited()) {
    const staged = hashOf(stage.file(entry));
    if (copies.includes(entry)) {
      copyInto(stage.file(entry), stage.checkout(entry));
      if (hashOf(stage.checkout(entry)) !== staged) throw new Error(`${entry} differs from the stage after copying`);
    }
    if (hashOf(stage.checkout(entry)) === staged) stage.entries[entry].applied = staged;
  }
  stage.save();
  const documents = copies.filter(isDocument);
  for (const entry of documents) copyInto(stage.checkout(entry), path.join(backup, entry));
  out.write(`copied ${copies.length} file(s), backed up ${documents.length} document(s) in ${backup}\n`);
  return 0;
}

export function main(args, { root, backup = BACKUP, out = process.stdout, err = process.stderr }) {
  const positional = [];
  let dryRun = false;
  let target;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--dry-run') dryRun = true;
    else if (args[i] === '--root') target = args[++i];
    else positional.push(args[i]);
  }
  const [command, dir, ...rest] = positional;
  const arity = { stage: rest.length > 0, import: rest.length === 3, status: true, check: true, diff: true, apply: true };
  if (dir === undefined || !arity[command] || (command !== 'stage' && command !== 'import' && rest.length > 0)) {
    err.write(USAGE);
    return 2;
  }
  try {
    const stage = Stage.open(dir, command === 'stage' || command === 'import' ? root : undefined);
    if (target !== undefined) stage.root = path.resolve(target);
    switch (command) {
      case 'stage':
        return stageFiles(stage, rest, out);
      case 'import':
        return importWorktree(stage, rest[0], path.resolve(rest[1]), rest[2], out);
      case 'status':
        return status(stage, out);
      case 'check': {
        const found = findings(stage);
        for (const finding of found) out.write(`${finding}\n`);
        return found.length > 0 ? 1 : 0;
      }
      case 'diff':
        return diff(stage, out);
      default:
        return apply(stage, { dryRun, backup }, out);
    }
  } catch (error) {
    if (!(error instanceof Refusal)) throw error;
    err.write(`${error.message}\n`);
    return 1;
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  process.exitCode = main(process.argv.slice(2), { root });
}
