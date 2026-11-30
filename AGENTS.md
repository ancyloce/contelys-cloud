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
