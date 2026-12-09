---
name: verify-event-delivery
description: Check a change to the shared service library's outbox, relay or inbox against the TLA+ model of event delivery, which TLC checks in every order of steps up to its bounds. Use when a diff touches libs/service/outbox/ or libs/service/inbox/inbox.go or their migrations, or when someone asks whether an event can be lost, applied twice or reordered between an outbox and an inbox.
---

# Verify event delivery

`libs/service/tools/delivery-model/` holds a TLA+ model of how an event travels from a domain service's outbox to a subscription's inbox, and `check.sh` checks it with TLC. TLC tries every order of the model's steps, so it reaches interleavings that the package tests in `outbox/` and `inbox/` never set up, such as a consumer that goes on working after the group gave its partition to another.

## What it proves

**The promise.** An event whose transaction commits in the producer's outbox takes effect in the subscriber's database exactly once, and the events about one key take effect in the order their transactions committed.

**The harm when it breaks.** A subscriber applies a change twice, misses it, or applies an older state of a thing over a newer one, and nothing reports it: the inbox treats a repeat as done (`inbox.Consumer.consume`).

The rules in `Delivery.tla`, each checked in every reachable state:

| Rule | In plain words |
| --- | --- |
| `EffectOnce` | An event changes the subscriber's database at most once. |
| `KeyOrder` | The effects about one key follow that key's commit order: none comes early, and none is skipped while a later one takes effect. |
| `OffsetsSafe` | Neither the group's committed offset nor `inbox_positions` passes a record whose event has not taken effect, so no restart starts past one. |
| `OutboxSafe` | The relay never deletes a committed event that Kafka does not hold. |
| Progress | Once faults stop, every event takes effect. TLC checks it as "no deadlock": the model's `Done` step is enabled only when every event has taken effect and the outbox is empty. |

**Bounds.** Three events (`a1` and `a2` about key `a`, `b1` about key `b`), two relay instances, two consumers of one subscription, a relay batch of 2, at most 2 faults in a behaviour and at most 5 records in the partition. A fault is a failed relay round, an ended relay session, a failed handler or effect, or a reassignment of the partition. `MC.cfg` checks a subscription that starts from Kafka's committed offset, `MCKeepPosition.cfg` one with `inbox.Options.KeepPosition`.

**Assumptions**, which the model takes as given and does not check:

- Every record of the topic lands in one partition. Per-key order needs only the partition of the key, which `kgo.StickyKeyPartitioner` keeps.
- franz-go v1.22.3: the records of one `ProduceSync` reach a partition in order, and a record that fails fails the later ones of its partition. `SetOffsets` drops the fetches already buffered for the partition (`stopSession` in `consumer.go`). The coordinator refuses an offset commit from a member of an older generation. With `BlockRebalanceOnPoll`, a member joins only between its polls.
- PostgreSQL: a statement sees the rows committed before it started; `INSERT ... ON CONFLICT DO NOTHING` waits for a concurrent insert of the same key and then conflicts; an advisory lock ends with its session.
- A caller locks the thing's row before `outbox.Write`, as the doc comment of `outbox.Write` requires for the order promise. The model treats the lock and the write as one step.
- A poll hands over one record or every record the partition holds, and the offset commit runs once a poll's records are done or one failed.

**Left out.** The inbox's retention (the Purging job): an event replayed after its identifier was purged takes effect again. Dead letters (`ErrUndecodable`), `AfterCommit`, `outbox.Positions` and `outbox_positions`, a database restore, several partitions or topics, and Kafka losing acknowledged records. A pass covers the model within its bounds, not the whole system.

## Coverage and sync

Sync commit: `libs/service` at **`cb06fa9`** (tag `v0.1.4`). At that commit each action of `Delivery.tla` was confirmed to describe the code it cites:

| Model action | Code in `libs/service` |
| --- | --- |
| `WriteEvent`, `CommitTx` | `outbox/outbox.go`: `Write`, and the caller's transaction |
| `TakeLock`, `LoseLead`, `SessionEnds` | `outbox/relay.go`: `Relay.lead` |
| `ReadBatch`, `Produce`, `DeleteBatch`, `RoundFails` | `outbox/relay.go`: `Relay.publish` |
| `Poll`, `CommitOffset`, `HandlerFails` | `inbox/inbox.go`: `Consumer.Run`, `Consumer.consumeFetches` |
| `CheckInbox` | `inbox/inbox.go`: `Consumer.consume` (the repeat check and the handler) |
| `CommitEffect` | `inbox/inbox.go`: `Consumer.commit`, `Consumer.writePosition` |
| `Reassign`, `Start` | `inbox/inbox.go`: `Consumer.assign`, `Consumer.recordedPositions` |
| Tables | `outbox/migrations/00001_outbox.sql`, `inbox/migrations/00001_inbox.sql` |

Runs that confirmed it, on 2026-12-08, at a load of 8 to 11 from other sessions:

- 13:43 to 13:49: both configurations pass, at 8,580,658 and 8,608,396 distinct states.
- 13:49 to 13:55: `--mutants` passes; each of the six variants breaks its rule.
- Then this skill was followed on a scratch change that removed the `RowsAffected() == 0` check from `Consumer.commit`. Step 2 brought `CommitEffect` in line, and the check failed in both configurations on `EffectOnce` in 12 steps: consumer `c1` runs the handler of `a1`, the group gives the partition to `c2`, `c2` runs the handler of `a1` too, both commit, and the effect is applied twice. After the scratch change was dropped, `--mutants` passed again at the same state counts (done 14:04).

## 1. Does the change touch it?

From the parent repository's root:

```sh
git -C libs/service diff cb06fa9 -- outbox/outbox.go outbox/relay.go outbox/migrations inbox/inbox.go inbox/migrations
```

For a change in a worktree of `libs/service`, give that worktree's path to `-C` instead. An empty diff means the model still describes the code: run the check only if you want the evidence. A diff that touches only lines the table does not cite, such as telemetry, logging, the lag gauge or `Consumer.leave`, changes no action: say so, and move the sync commit as step 5 says. Any other hunk changes an action: go on.

## 2. Bring the model in line with the change

For each hunk, open the action that cites its function and make it do what the changed code does. Keep one action to one indivisible step of the code: one SQL statement or transaction, one record appended to Kafka, one offset commit. Add a variable when the code gains state that a later step reads. Never weaken a rule or tighten a fault's guard to make a check pass: a rule changes only when the owner of the repository changes the promise.

## 3. Run the check

From the parent repository's root:

```sh
bash libs/service/tools/delivery-model/check.sh            # both configurations
bash libs/service/tools/delivery-model/check.sh --mutants  # also the six broken variants
```

It needs Java 11 or later, and downloads TLA+ tools v1.7.4 once into `~/.cache/tlaplus`, checked against a pinned SHA-256. TLC uses every core: on 2026-12-08, at a load of about 8 from other sessions on this workstation, each configuration explored about 8.6 million distinct states in about 2.5 minutes, and `--mutants` added about 1 minute (13:49 to 13:55 in all). Run `--mutants` whenever you edit `Delivery.tla`: each file in `mutants/` breaks the model as a plausible change of the code would, and its rule must catch it. When a script prints "no longer changes Delivery.tla", your edit moved the line it targets: update its `s|...|...|` line to the new text, keeping what it breaks.

## 4. Read the result

- `pass  MC.cfg: no rule breaks (N distinct states found)` for both configurations, and `pass  mutant ...` for each variant, is a pass.
- `FAIL` names TLC's output file, which holds the broken rule and its shortest path of steps, and keeps the run's copy of the model beside it. Read every failing run with the pstack `/statechart` skill, pointed at that copy's `MC.tla` and the failing configuration: it tells the path as numbered steps and lists every rule that breaks. When the check passes, `/statechart` draws how the system moves between states, but above its state budget it draws nothing, and this model has millions of states. If `/statechart` cannot find TLC, give it the jar that `check.sh` caches, `~/.cache/tlaplus/tla2tools-1.7.4.jar`; its error message says how.
- One break can show under two rules: an effect applied twice also breaks `KeyOrder`, whose sequence then holds the event twice.

Then tell a real bug from a modeling error. Replay the path against the code, one action at a time, using the coverage table.

- **The code can take every step.** This is a finding: report it to the user as the rule's plain sentence above and the path in the code's words, such as "consumer `c1` runs the handler of `a1`; the group gives the partition to `c2`, which starts at offset 0 and runs the handler of `a1` too; `c1` commits; `c2`'s insert of the marker conflicts, and its effect commits all the same". Leave the product code and the rule as they are unless the user asks for a fix.
- **The code cannot take a step,** for example a guard that the action lacks, or an action that does two things the code does in two transactions. This is a modeling error: correct the action to match the code and run again.

## 5. Move the sync commit

Only once you have read every function in the coverage table at the new commit and confirmed that its action describes it, and the check passes with `--mutants`, replace `cb06fa9` in this file, in the "Sync commit" line and in step 1, with the new commit of `libs/service`. Add a row to the table for a function that a new action stands for. The model's files live in the `libs/service` sub-repository and this skill in the parent repository: leave both uncommitted for the owner, as `CLAUDE.md` says.
