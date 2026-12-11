# Repository Guidelines

## Project Structure

`contelys-cloud` is an Nx parent workspace mounting 21 Git submodules: 15 domain services (`services/`), 3 platform deployables (`platform/`: Edge, Public Delivery, Workers), Authoring (`apps/authoring/`), shared contracts (`contracts/`), and the shared Go service library (`libs/service/`). Deployment assets live under `deploy/`, repository checks under `tools/`, and shared documentation under `docs/`.

Cross-cutting architecture invariants (full topology and delivery details live in `docs/DESIGN.md`):

- **Languages.** Every deployable's own code is Go except Collaboration (Node/TypeScript) and Authoring (React/TypeScript); only Workers' sandbox images may use another language (ADR 0067).
- **Boundaries.** Each domain service owns its own PostgreSQL database. Inter-deployable calls go through Edge's internal listener via OpenAPI contracts with `application/problem+json` errors (ADR 0054). Events leave through outboxes onto Kafka with inbox deduplication; job requests reach Workers through its API (Kafka carries events only).
- **Independence.** Deployables release independently, import no other deployable (shared Go code comes from `libs/service` at a pinned tag; contracts come as a versioned package; only `contract-test` reads `contracts/` directly), and keep published contracts additive-only and compatible with neighboring versions (ADR 0032, ADR 0057).

## Build, Test, and Development Commands

```sh
git submodule update --init
npm ci
git config core.hooksPath tools/git-hooks   # once per clone: structure check before commit
node tools/repo-status.mjs                  # checkout, pointer, tags, PRs, pipeline per sub-repo
node tools/structure-check.mjs              # structure check (add --checked-out <dir>... before staging a pointer)
node tools/doc-check.mjs <file>...          # Markdown validation (add --as <repo-path> for staged files)
node --test tools/*.test.mjs tools/git-hooks/pre-commit.test.mjs .claude/hooks/*.test.mjs
npx nx run <project>:<target>
npx nx run-many -t lint test build contract-test scenario-test breaking --projects=<project>,... --outputStyle=static --skip-nx-cache
GOWORK=off go test ./<package> -run <TestName>   # run one Go test inside a project directory
```

- **Submodule caveat for Nx.** `nx affected` runs no target for changes inside a sub-repository because Nx 24 sees only the bare project path (see `.github/workflows/ci.yml`). Name the touched projects with `npx nx run-many --projects=...`, or list affected projects with `npx nx show projects --affected`.
- **Evidence output.** Nx 24 defaults to `summary` (run counts only) under AI agents and replays cached runs. Pass `--outputStyle=static --skip-nx-cache` whenever target output is evidence.
- **Targets and structure check.** Fixed target names are `lint`, `test`, `build`, `contract-test`, `scenario-test`, `image`, and `breaking`; a project gains targets with its first code (`npx nx show project <name>` lists existing ones). Two structure-check findings wait for the owner without failing: missing `CODEOWNERS` (statement 8) and unmounted, uncommitted placeholder deployables (statement 10). Every failure it reports is a defect.

## Coding Style & Naming

Match nearby code. Use `gofmt` for Go, two-space indentation in JavaScript, YAML, and JSON, and descriptive kebab-case file names for docs and deployment assets. Keep project slugs and paths consistent with `docs/LAYOUT.md`, and domain terms consistent with `GLOSSARY.md`. Do not commit `go.work` or `go.work.sum`. Never add secrets to configuration or test fixtures, and never read `.env` files or print a process's or container's environment (`env`, `printenv`, `/proc/*/environ`, `docker inspect` without `--format`, `docker compose config`, `exec ... env`).

## Testing Guidelines

Use Node's built-in test runner (`node --test`) for repository checks and hooks. For project changes, run the smallest targeted test first (for Go, `GOWORK=off go test ./<package> -run <TestName>`), then run CI's target set for every touched project with `npx nx run-many --projects=... --outputStyle=static --skip-nx-cache`. Add regression coverage for changed invariants and preserve existing test naming patterns.

## Where to Look

- **`docs/LAYOUT.md`.** Repository layout standard. Read before creating/moving files, naming modules/packages/images/tags, or changing `project.json`, `nx.json`, `.gitmodules`, `version-manifest.yaml`, or CI.
- **`docs/DESIGN.md`.** Architecture sections 01 to 10. Read the area's section before changing or describing behavior (section 09: deferred in phase 1; section 10: open decisions).
- **`.scratch/phase-1-platform/spec.md`** (and sibling issues). Cross-deployable requirements omitted from sub-repository designs; check before changing neighbor expectations, availability, or topology.
- **`docs/archive/`** (root and sub-repositories). Superseded documents kept as history; the current design is `docs/DESIGN.md`.
- **`GLOSSARY.md`.** Canonical domain terms (such as "deployable" vs "domain service", "job" vs "task", "release" vs "product version"); avoid terms marked *Avoid*.
- **`CODING_STANDARDS.md`.** Standards review rules, binding documents, and tooling-enforced checks; read before reviewing a diff.
- **`docs/agents/`.** Issue tracker layout (`issue-tracker.md`), five triage statuses (`triage-labels.md`), and parent vs. sub-repository ADR/glossary conventions (`domain.md`).

## Repository Rules

- **Git history ownership.** Only the owner of the repository writes history, here and in every sub-repository: staging (`add`, `rm`, `mv`), commits, stashes, resets, merges, rebases, cherry-picks, reverts, tags, forced branch moves and pushes, and the same operations through GitHub: merging a pull request, creating a release, syncing a fork, and API writes to Git data or file contents. An agent may do the rest, such as reading, `fetch`, `pull` and `clone`, branches, checkouts and worktrees, and the GitHub CLI for pull requests and issues. It leaves its changes unstaged, lists the changed files and proposes the commit message, even when asked to commit. The hook `.claude/hooks/git-writes.mjs`, registered in `.claude/settings.json`, refuses the owner's operations. It matches the text of a command, so it stops accidental writes, not deliberate ones: never route one of them through an alias, a script or another tool.
- **Submodules and Nx.** `docs/LAYOUT.md` takes precedence over Nx plugin skills. Every target is an explicit command in `project.json`, no Nx plugin or generator scaffolds projects, and the root `package.json` pins only Nx. A directory listed in `.gitmodules` is its own repository (`git -C <project directory>`): changes inside it belong to that sub-repository, and its modified pointer in the parent stays uncommitted. An unlisted deployable directory is a placeholder holding only `project.json` until the owner mounts its sub-repository. Only the owner adds submodules and only CI moves their pointers.
- **Versioning.** A sub-repository version tag `v<major>.<minor>.<patch>` rises by the smallest step (`v0.1.0` to `v0.1.1`; only a major update raises a higher number). Product versions keep the date form of [ADR 0057](docs/adr/0057-compatibility-reaches-the-latest-product-version.md).
- **Untracked documents, backups, and worktrees.** Only `docs/LAYOUT.md` is committed; every other file under `docs/` and `.scratch/` (here and in sub-repositories) lives only in the working copy and is backed up to `/root/backup/contelys-cloud`. After changing a document, refresh the backup from the root of this repository:

  ```sh
  find . \( -name node_modules -o -name .nx -o -name .git -o -path ./.claude/worktrees \) -prune -o -type d \( -name docs -o -name .scratch \) -print | rsync -ar --files-from=- ./ /root/backup/contelys-cloud/
  ```

  Write ticket code in a worktree of its sub-repository so uncommitted changes stay isolated. Because a worktree holds only committed files, edit documents in the main checkout; a background session that may not edit the main checkout edits them in a stage of `tools/docs-stage.mjs` and copies them back with `apply` (which refuses concurrent overwrites and refreshes backups).
- **Cleanup requests.** Treat a request to clean up, standardize, or remove outdated material in `docs/`, `deploy/`, or configuration as a whole-pass job covering stale content, index entries, inconsistent keys, and unused environments. Before deleting untracked documents, list the proposed scope with file counts and wait for confirmation.

## Agent Workflow

Use Semble search to locate code and navigate directly to returned files. Before editing, check `git status`, `node tools/repo-status.mjs`, `git log -5` in each touched repository, and any ticket's `**Claimed by:**` line; never overwrite concurrent edits. Report material changes, observed proof, proposed commit messages, and unresolved risks.

## Engineering Rules

### Design & Scope

- **Laziness protocol.** Bias to deletion and the smallest change that solves the problem.
- **Experience first.** Optimize for the user's or operator's result over implementation convenience.
- **Foundational thinking.** Name the core data structures before writing logic.
- **Subtract before you add.** Delete obsolete adapters first, then design around what remains.
- **Redesign from first principles.** When a requirement clashes with the current shape, integrate it as if it had been there from day one instead of layering workarounds.
- **Exhaust the design space.** On non-trivial or ambiguous design choices, build two or three competing prototypes and pick from evidence.
- **Outcome-oriented execution.** Converge directly on the target design without throwaway compatibility layers in internal code. Published cross-deployable contracts remain additive-only under ADR 0032 and ADR 0057.

### Structure & Invariants

- **Minimize reader load.** Collapse unnecessary layers, pass-through wrappers, and hidden state while keeping the mandatory service layers in `docs/LAYOUT.md`.
- **Model the domain.** Encode repeated rules in one structure instead of scattered conditionals.
- **Boundary discipline.** Validate at the boundary and trust internal types.
- **Type system discipline.** Make illegal states unrepresentable with types.
- **Make operations idempotent.** Design handlers, scripts, and deployments so retries converge on the same end state.
- **Migrate callers then delete legacy APIs.** Finish migrating every caller and delete a legacy internal API in one wave. Published cross-deployable contracts follow ADR 0032 and ADR 0057 instead.

### Debugging & Verification

- **Fix root causes.** Reproduce the failure and trace it to the underlying cause before changing code.
- **Attack the premise.** When fixes keep failing, write down the shared assumption behind the failed attempts and test it directly.
- **Sequence work into verifiable units.** End each small unit with a check before starting the next.
- **Test behavior, not implementation.** Assert observable caller, neighbor, or operator behavior at the seam so refactors keep tests green.
- **Prove it works.** Run the real flow and show the actual observed output (using `--outputStyle=static --skip-nx-cache` for Nx targets), rather than a build log or summary count.
- **Explain the number.** Before reporting a benchmark or performance figure, run `/pstack:benchmark-checklist` and state what limits the measurement.

### Execution & Tooling

- **Separate before serializing shared state.** Isolate concurrent attempts in their own worktrees instead of coordinating through locks.
- **Guard the context window.** Route bulk reading and broad exploration to subagents and return only distilled findings.
- **Never block on the human.** Proceed on reversible working-tree work and show the result. Pause only for irreversible actions and owner-only gates: Git history writes, deleting untracked documents outside Git (`docs/` or `.scratch/`), and unresolved ADR conflicts.
- **Build the lever.** Turn repeatable manual steps into a script so a reviewer can rerun them.
- **Encode lessons in structure.** Turn repeated corrections into a lint rule, type check, hook, or script instead of relying on prose alone.
