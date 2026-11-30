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

## Commits & Pull Requests

Follow the established concise, imperative style with a conventional prefix, often with an emoji, such as `✨ feat: ...`, `🔧 chore: ...`, or `📝 docs: ...`. PRs should explain the behavior and affected projects or submodule pointers, link the relevant issue or ADR, and list verification commands. Include screenshots only for visual changes.

## Agent Workflow

Trace the behavior and owning invariants before editing. Use Semble search to locate implementations; navigate directly to returned files. Check `git status` before work, avoid overwriting concurrent changes, and leave Git staging, commits, and pushes to the repository owner. Report material changes, proof, and unresolved risks.
