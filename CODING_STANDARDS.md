# Coding standards

These are the rules that a Standards review applies to a diff in any repository of Contelys. Apply every rule to every hunk that it can touch. The rules come from what the reviews of Edge, Identity, Notifications and Organization Access found more than once. Each rule here is a judgement call: report it as one, with its ID. A breach of a binding rule, listed below, is a hard finding.

## What a review skips

Tooling enforces these, so a review does not report them:

- `gofmt`, `go vet` and gitleaks, which each Go project's `lint` runs.
- The layer check, `test/layers/`, which the `lint` of each domain service runs (rule 6 under "Layers" in `docs/LAYOUT.md`).
- The seam check, `test/seams/`, and the check of the comments' width, `test/comments/`, which `lint` runs in each deployable that has tests. The first finds a test outside the seams of the layout record, a test tool in the binary, an image that the record does not name or no digest pins, a path that leaves the project, and in Notifications a call of the scenarios' `admin`, which writes the database as its owner, outside `test/scenario/staging_test.go` and the readiness scenario (Notifications ADR 0003). A write as the owner by any other route is left to the review. The second finds a comment line wider than the deployable's limit.
- The structure check, `tools/structure-check.mjs`, and the document check, `tools/doc-check.mjs`.

A finding that the ticket's Comments record as declined is not raised again on the same argument, unless the diff changes what the decline rests on. A new failure scenario against the same code is a new finding: report it with its scenario.

## Where the binding rules are

A breach of these is a hard finding. Cite the file and the rule:

- `docs/LAYOUT.md`: "Layers", "Domain model", "Go", "Dependencies", "Shared code" and "Naming convention". The reviews found these most often: a use case that is not the transaction boundary (rule 1 under "Layers"), a rule between states decided in SQL or in a store instead of `domain/`, a client of another deployable outside `infrastructure/`, and the shared service library pinned by a pseudo-version instead of a tag.
- The layout record of the deployable that the diff touches: its tree, "Targets", "Code generation", "Libraries" and "Test seams". These are Edge ADR 0002, Identity ADR 0009, Notifications ADR 0002 and Organization Access ADR 0003. A record that the layout record's "Test seams" names binds as it does: Notifications ADR 0003 says what a scenario may stage in the database, and that the same scenario removes it. The record states what the code does, so a change that adds a directory, imports a module that the record does not list or changes a target's command amends the record in the same change.
- `GLOSSARY.md`: a name in the code uses the glossary's term, never a word that it marks _Avoid_. Example: "Delivery" on its own and "Retry" in Notifications, "service" on its own in a name.
- `AGENTS.md`, "Coding Style & Naming" and "Testing Guidelines".

## Comments

- **C1.** A doc comment begins with the name that it documents, and says in full sentences what the thing is or does, and why.
- **C2.** A comment cites the design by its section, as in "section 04", and a decision record by its glossary name, as in "Edge ADR 0002". A bare "ADR 0030" names a record of the parent repository.
- **C3.** A changed comment paragraph is reflowed whole, so that no line breaks off short. `lint` checks its width.
- **C4.** A comment or a document claims what the code enforces, and no more. Example: Edge's `Dockerfile` said that apt "installs no new package", which `--only-upgrade` does not enforce.

## Names

- **N1.** A name says what the value holds or what the function does. A parameter keeps one meaning at its callers and inside its function. Examples: Edge's `covers(route, other)`, called as `covers(other, websocket)`; `open`, which returns a count; `Failed`, for a function that counts; `now`, for a zero timeout.
- **N2.** A test's name is a sentence about the behaviour, never a milestone or a ticket. A scenario's ID sits in its comment, as in Edge's `test/scenario/apply_test.go`. Example: `TestM2…` in Notifications.
- **N3.** A limit or a bound has a name that says what it bounds. Example: Identity's `edgeForm`, whose limits 16, 253 and 128 were numbers only.

## Types

- **T1.** A quantity carries its unit in its type: `time.Duration`, or a small type such as Edge's `Milliseconds`, never an `int` whose name holds the unit.
- **T2.** Values that always travel together become one type, and code uses the type that the domain already has. Examples: a certificate and its key; Organization Access's `answers.Service.Role`, which took a scope's kind and identifier as two strings although the domain has `Scope{Kind, ID}`.
- **T3.** A choice has a name of its own, never a sentinel or a flag argument. Examples: `-1` for "do not check"; `refuseAtMail(t, 0)` for "stop refusing".
- **T4.** A parameter takes as many values as the function reads. A variadic parameter of which only the first value is read is a plain parameter.

## Structure

- **S1.** One function builds one identifier or one format, and every site calls it. Example: Edge's `externalRouteID`, used by the renderer and by the trial load.
- **S2.** A file changes for one reason. A concern that grows moves into a file of its own, as Edge's WebSocket routes moved into `websocket.go`.
- **S3.** A fact has one source. Code reads what a contract, generated code or embedded metadata already holds, and never restates it by hand. Examples: Organization Access restated the contract's routes as strings to decide which need a workload token; the domain's `none` was spelled in two queries.
- **S4.** Code that cannot run is removed: a guard that no caller can trigger, a nil check of what the composition root always supplies, a branch that an earlier one covers, `_ = n`, and a parameter, a result or a function that no caller uses. The change that leaves code without a caller removes it.
- **S5.** A failure or an override is never silent. Code that cannot do what it was asked returns an error or tells the operator, and a health check can fail. Examples: Notifications' send run that completed silently without an open send attempt; Identity's `Open`, which overrode the pool size of the address without a word.
- **S6.** Every wait has a deadline, and work that a caller without a credential can start is bounded. Examples: Identity's shutdown under `context.WithoutCancel` with no timeout; its `GET /metrics`, which read the database for each scrape with no limit on scrapes in flight.
- **S7.** Go walks a map in random order, so code sorts the keys before a map's contents reach output, a test expectation, a generated file or anything else compared byte for byte. Example: Notifications' `violations`, which walked the personal values of the telemetry sample in a map's order.

## Tests

- **X1.** A test sits at the seam that its layout record names for its rule. Example: in Edge, a validation rule's failing fixture sits beside the code that owns the rule, and an exit code is tested beside the command (Edge ADR 0002).
- **X2.** A neighbour is a fake in the test process, generated from its contract where it has one. It records what it receives, so that a scenario asserts without a side channel.
- **X3.** A scenario asserts what a caller, a neighbour or an operator observes, never a table of the deployable. The exceptions are the ones that a record names: Notifications ADR 0003, and the audit table of Organization Access ADR 0003.
- **X4.** Setup that repeats becomes a helper beside the existing helpers. A helper that only passes its arguments on is inlined.
- **X5.** Keys and certificates are written only into a temporary directory of the test, never into the project.
- **X6.** A check can fail. An assertion that the setup makes true whatever the code does proves nothing, and a check over a collection fails when the collection is empty. Examples: Identity's check of the telemetry sample, which passed on an empty sample; a scenario that checks that an event is no repeat, where the inbox drops a repeat before the handler.
- **X7.** A test waits for a signal with a deadline, never for a fixed time. To assert that nothing happened, it waits for a later signal that shows the deployable went past the point where it would have happened.
- **X8.** A failure message shows what was observed: the body of an answer, through the suite's helper for it, and not the `%v` of a response.
