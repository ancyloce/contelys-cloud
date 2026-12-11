---
name: ticket
description: Implement one ticket end to end, test-first and with a two-axis review recorded in the ticket, and hand the owner the change list.
disable-model-invocation: true
argument-hint: <path to the ticket file>
---

# Ticket

Work the ticket at `$ARGUMENTS`, one ticket of one deployable under `<deployable>/.scratch/<feature>/issues/<NN>-<slug>.md`, from claim to hand-over. If no path was given, ask for it.

`AGENTS.md` holds the rules of the repository, and each step below adds what only a ticket needs. The deployable's plan (`<deployable>/docs/PLANS.md`, section "How an agent works a ticket") holds its target names, its seam record and its tracks, and wins on those. Where that section says a background session cannot work a ticket, the staging route of `AGENTS.md` has replaced it: in a background session, read [background.md](background.md) before step 1.

Only the owner writes Git history, so every step leaves its work in the working tree and the hand-over is a change list.

## 1. Claim

For every repository the ticket touches, run `node tools/repo-status.mjs`, `git -C <repository> log -5` and `find <directory> -mmin -60`, and run `ListAgents`: ask a busy session on the same deployable with `SendMessage` which tickets and files it holds. A ticket whose files another session changed in the last hour is that session's. Then read the ticket's `**Status:**` and `**Blocked by:**` lines. Unless the prompt hands you the ticket anyway, as for the fixes after the owner's commit, stop and go to step 7 when any of these holds:

- another session's `**Claimed by:**` line is on the ticket, or a busy peer holds its files;
- the status is not `ready-for-agent`;
- a ticket, library ticket, X item or gate in `**Blocked by:**` is not `resolved`.

Otherwise add your claim line, and note under the ticket's "Comments" each touched repository's `HEAD` as the **base**, the fixed point of the review in step 5, and the failures that `node tools/structure-check.mjs` reports before your first edit, the baseline of step 4.

Done when the ticket carries your claim, its bases and the structure check's baseline, or you know who or what blocks it.

## 2. Read

Read the ticket, its milestone file, the plan's section named above, the sections of the spec and the design that the ticket names, and the deployable's layout decision record (the one on its layout, targets and test tools: its tree and its "Test seams"). Read the decision records of the area as `docs/agents/domain.md` says. State the ticket's title.

Done when you can name, for each criterion of the ticket, the seam that will prove it and the file it lands in.

## 3. Build test-first

Use the `tdd` skill. The seams of the layout record are the confirmed seams that `tdd` asks for; a criterion that needs a seam the record lacks is a question for the owner, so stop and go to step 7. Run the loop with the project's own tool, for Go `GOWORK=off go test ./<package> -run <TestName>` in the project directory.

Before your first edit of each document, keep a pristine copy outside the repository: step 5 diffs against it, and the backup is no base, because any session may refresh it.

Keep the documents in step with the code:

- A point that the ticket confirms becomes a sentence in the design, in the same change.
- A point that contradicts the design or a decision record becomes a new record with `status: proposed`, and the ticket waits for the owner.
- Every other statement of the same fact changes with it: search the spec, the plan, the milestone files, the neighbours' tickets and `GLOSSARY.md` with `command grep`.

Done when every criterion has a test that went red and then green, and no document states a fact that the code now contradicts.

## 4. Check

`nx affected` runs no target for a change inside a sub-repository, because Nx sees only the bare path of the project's root (the comment in `.github/workflows/ci.yml` explains it). Name the projects instead: the ticket's deployable, plus `contracts`, `libs-service` or any other project whose files the change touched. Run CI's target set and the structure check:

```sh
npx nx run-many -t lint test build contract-test scenario-test breaking --projects=<project>,<project> --outputStyle=static --skip-nx-cache
node tools/structure-check.mjs
```

A scenario suite takes ten to twenty minutes, longer than one foreground command may run, so start the first command with `run_in_background` and keep working until it reports.

Done when every task passes and the structure check reports no failure it did not report before the ticket. Keep the decisive lines for step 7.

## 5. Review

Use the `code-review` skill once, and give it:

- **The diff.** Nothing is committed, so for each touched repository it is `git -C <repository> diff <base>` plus the files that `git -C <repository> ls-files --others --exclude-standard` lists. No Git diff shows a document, so add `diff -u` of each changed document against its pristine copy.
- **The spec.** The ticket and the sections of the spec that it names.
- **The standards.** `docs/LAYOUT.md`, sections "Structure of a domain service" and "Dependencies", and the deployable's own decision records.

Once both axes have reported, and before any fix, write every finding under the ticket's "Comments" with its axis, Standards or Spec, the date and your session. Ticket numbers repeat across deployables, and the ticket outlives the conversation, so step 6 works from that list.

Done when every finding of both axes stands in the ticket's "Comments".

## 6. Fix and close

Work through the recorded list. Each finding is fixed, or carries its reason in the ticket: deferred to a named ticket, or waiting for the owner. Re-check a fix inline: one review round per ticket. Run step 4 again after the last fix.

Then bring the records in line:

- Tick each criterion, and add a dated entry under "Comments" with your session and the place of each piece of evidence.
- Set the status in the ticket and in its row of the milestone file. When your part is done and the owner's remains (the commit, the push and its green CI run, a tag, a decision record to accept), the status is `ready-for-human`, and "Comments" lists what it waits for. It becomes `resolved` once nothing remains for anyone. Remove your claim when the ticket leaves your hands.
- When an estimate or a predecessor changed, change the ticket, its row, the milestone's status line and the plan's totals together.
- Refresh the backup of the documents from the root of the parent repository:

  ```sh
  find . \( -name node_modules -o -name .nx -o -name .git -o -path ./.claude/worktrees \) -prune -o -type d \( -name docs -o -name .scratch \) -print | rsync -ar --files-from=- ./ /root/backup/contelys-cloud/
  ```

Done when the ticket, the milestone file and the plan agree with each other and with the evidence.

## 7. Report

End with this report, every part filled or marked "none":

```markdown
**Ticket:** <NN>: <title>, now <`ready-for-human`, `resolved`, or blocked>

**Ready for human:**
- `<repository>`: <changed files, documents marked>. Commit message: `<gitmoji> <type>: <summary>`, in the style of its `git log`
- <each act the ticket waits for: a decision record to accept, a seam to confirm, a tag>

**Blocked:** <what blocks, on whom or what, and the action that clears it>

**Evidence:** <the decisive lines of step 4, and the date of the review entry in the ticket>
```
