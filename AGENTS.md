# Repository Guidelines

## Project Structure

`contelys-cloud` is an Nx parent workspace. Deployable projects live under `services/`, `platform/`, and `apps/`; shared API and event contracts are in `contracts/`; the shared Go service library is in `libs/service/`. Deployment assets are under `deploy/`, repository checks under `tools/`, and architecture and layout documentation under `docs/`. Most deployables and shared components are Git submodules: changes inside one belong to that sub-repository, while this repository records only its pointer.

## Build, Test, and Development Commands

```sh
git submodule update --init
npm ci
node tools/structure-check.mjs
node --test tools/structure-check.test.mjs
node --test tools/doc-check.test.mjs
npx nx run <project>:<target>
npx nx affected -t lint test build contract-test scenario-test breaking
```

Use `node tools/doc-check.mjs <file>...` for focused Markdown validation. Prefer Nx targets over invoking project tooling directly; CI runs the structure check and affected targets.

## Coding Style & Naming

Match nearby code and keep changes narrow. Use `gofmt` for Go, two-space indentation in JavaScript, YAML, and JSON, and descriptive kebab-case file names for docs and deployment assets. Keep project slugs and paths consistent with `docs/LAYOUT.md`. Do not commit `go.work` or `go.work.sum`, and never add secrets to configuration or test fixtures.

## Testing Guidelines

Use Node’s built-in test runner for repository checks (`*.test.mjs`). Run the smallest relevant test first, then the affected Nx targets when project code or contracts change. Add regression coverage for changed invariants and preserve existing test naming patterns.

## Git Rules

Only the owner of the repository writes history, here and in every sub-repository: staging (`add`, `rm`, `mv`), commits, stashes, resets, merges, rebases, cherry-picks, reverts, tags, forced branch moves and pushes, and the same operations through GitHub: merging a pull request, creating a release, syncing a fork, and API writes to Git data or file contents. An agent may do the rest, such as reading, `fetch`, `pull` and `clone`, branches, checkouts and worktrees, and the GitHub CLI for pull requests and issues. It leaves its changes unstaged, lists the changed files and proposes the commit message, even when asked to commit. The hook `.claude/hooks/git-writes.mjs`, registered in `.claude/settings.json`, refuses the owner's operations. It matches the text of a command, so it stops accidental writes, not deliberate ones: never route one of them through an alias, a script or another tool.

## Agent Workflow

Trace the behavior and owning invariants before editing. Use Semble search to locate implementations; navigate directly to returned files. Check `git status` before work, avoid overwriting concurrent changes, and leave Git staging, commits, and pushes to the repository owner. Report material changes, proof, and unresolved risks.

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
- **Explain the number.** Before reporting a benchmark or performance figure, run `/benchmark-checklist` when available and state what limits the measurement.

### Execution & Tooling

- **Separate before serializing shared state.** Isolate concurrent attempts in their own worktrees instead of coordinating through locks.
- **Guard the context window.** Route bulk reading and broad exploration to subagents and return only distilled findings.
- **Never block on the human.** Proceed on reversible working-tree work and show the result. Pause only for irreversible actions and owner-only gates: Git history writes, deleting untracked documents outside Git (`docs/` or `.scratch/`), and unresolved ADR conflicts.
- **Build the lever.** Turn repeatable manual steps into a script so a reviewer can rerun them.
- **Encode lessons in structure.** Turn repeated corrections into a lint rule, type check, hook, or script instead of relying on prose alone.
