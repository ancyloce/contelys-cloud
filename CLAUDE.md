# CLAUDE.md

This file extends `AGENTS.md` for Claude Code (claude.ai/code). Shared project structure, commands, pointers, repository rules (Git history, document backups, worktrees, submodules), and engineering rules live in `AGENTS.md` and are imported below. This file carries no Nx block on purpose: leave unanswered the hint that Nx prints after a task to run `nx configure-ai-agents`, because that command would append the block again.

@AGENTS.md

## Parallel sessions

Other Claude Code sessions may edit this repository and its sub-repositories concurrently. Because documents are untracked, check more than Git before starting a ticket:

1. Run `node tools/repo-status.mjs`, run `git log -5` in each repository the ticket touches (`git -C <project directory>` for a sub-repository), and list files changed in the last hour with `find <directory> -mmin -60`.
2. Run `ListAgents`. If a busy session works on the same deployable, ask it with `SendMessage` which tickets and files it holds.
3. Read the ticket's `**Claimed by:**` line. A claimed ticket, or one whose files another session changed in the last hour, belongs to that session: take another ticket or agree a split through `SendMessage`.
4. Before writing code, add `**Claimed by:** <first eight characters of $CLAUDE_CODE_SESSION_ID>, <date>` below the ticket's `**Status:**` line (which keeps its five triage values). Remove the line when the ticket is resolved.

If a file changes under you, stop, reread it, and reconcile the two versions. Never overwrite another session's work: before copying a file from a staging tree back into the main checkout, confirm the checkout copy still matches the hash you recorded. Write ticket code in a sub-repository worktree; keep the ticket file in the main checkout (or stage edits through `tools/docs-stage.mjs` in background sessions).

## Shell conventions

The Bash tool runs zsh. Quote every glob or start with `setopt nullglob`, because an unmatched glob aborts the command. Avoid zsh-only expansions (`${(f)...}`) and glob qualifiers (`*(N/)`), which the safety check rejects or zsh refuses: use `bash -c '...'` or pipe into `while read -r`. Do not nest heredocs; write multi-line content with the Write tool. Do not chain unrelated commands with `&&` or `;`, because a hook or classifier refusing one part refuses the whole call.

Active hooks in `.claude/settings.json` (their own messages report what failed; keep these non-obvious caveats in mind):

- **PreToolUse (`Bash`).** `.claude/hooks/git-writes.mjs` enforces owner-only Git history writes. `.claude/hooks/deny-env-read.sh` enforces the secret-reading ban across the entire command text (including comments and `grep` patterns) and refuses every command when `jq` is absent.
- **PostToolUse (`Edit|Write`).** Runs `tools/doc-check.mjs` on Markdown files in this repository outside worktrees (check staged copies with `node tools/doc-check.mjs --as <repo-path> <staged-file>`) and `.claude/hooks/go-check.sh` on Go files (`gofmt`, `go vet` with `GOWORK=off` and file build tags, and `test/comments/` width; act on mid-edit package build errors once multi-file edits finish).

## Review findings and links

- **Code review findings.** Before fixing review findings, record them under the ticket's `## Comments` heading with each finding's axis (`Standards` or `Spec`), date, and reviewing session so they survive compaction and disambiguate repeating ticket numbers across deployables. Start fixing once every review agent has reported (unless the user says otherwise), working from the recorded list.
- **Document links and freshness.** Confirm every document or decision-record path with `ls` before linking, and cite a sub-repository's record with its glossary name (such as "Edge ADR 0003"). After editing documents, reread every touched file for stale names, contradicting facts, and mismatched ticket statuses (`tools/doc-check.mjs` checks syntax and links, not meaning). Record decisions and immutable evidence (commit, run id) in documents, leaving live checkout, pointer, PR, and pipeline state to `node tools/repo-status.mjs`.
