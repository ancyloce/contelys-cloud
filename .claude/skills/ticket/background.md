# A ticket in a background session

A background session may not edit the main checkout. Once it enters a worktree with `EnterWorktree`, it cannot reach the main checkout at all, so nothing could copy the work back. A detached worktree and a stage in the job's temporary directory give the same isolation and keep the way back open, so work there and leave `EnterWorktree` aside. `tools/docs-stage.mjs` carries the route, and its usage is at the top of the script.

1. **Step 1.** `node tools/docs-stage.mjs stage $CLAUDE_JOB_DIR/tmp/stage <ticket>`, write the claim and the bases into `<stage>/files/<ticket>`, and `apply` at once, so that other sessions see the claim.
2. **Code.** `git -C <sub-repository> worktree add --detach $CLAUDE_JOB_DIR/tmp/<project> <base>`. Edit and run the project's own tools there.
3. **Documents.** `docs-stage stage <stage> <path>...` for each further document you will change, new paths included, and edit `<stage>/files/<path>`. The stage's `base/` is the pristine copy of step 3. The Markdown hook skips the stage, so run `docs-stage check <stage>` after editing.
4. **Before step 4.** `docs-stage import <stage> <sub-repository directory> <worktree> <base>`, where the directory is the path in the repository, such as `platform/edge`, then `docs-stage apply <stage> --dry-run`, then `apply`. `import` refuses a file deleted in the worktree, so leave such a deletion to the owner and list it in the report. Step 4 runs in the main checkout, on what `apply` copied.
5. **Step 5.** The diff is `docs-stage diff <stage>`, code and documents together.
6. **Step 6.** `import` and `apply` after the fixes, before step 4 runs again, and `apply` once more after the records are brought in line. Each round checks against what the last one copied, and `apply` refreshes the backup of the documents it copies, in place of the backup command.
7. **A conflict.** `apply` copies nothing when the main checkout changed a staged file meanwhile. Read that version, merge your change into the stage, and apply again.
8. **At the end.** `git -C <sub-repository> worktree remove --force $CLAUDE_JOB_DIR/tmp/<project>`.
