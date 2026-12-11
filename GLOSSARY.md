# Contelys Cloud

A content creation and publishing platform delivered as SaaS and as private installations. This glossary fixes the words used in its architecture documents.

## Language

### Architecture

**Domain**:
A boundary that owns a set of business facts and the contracts, decisions and recovery for them.
_Avoid_: Service on its own, microservice

**Deployable**:
A separately shipped and versioned process.
_Avoid_: Service on its own

**Domain service**:
A deployable that hosts exactly one domain and is released by that domain's team.
_Avoid_: Microservice, Core

**Edge**:
The deployable that receives authoring and API traffic and routes calls between deployables. It hosts no domain.
_Avoid_: Gateway service, API gateway

**Workers**:
The deployable that performs jobs in sandboxes. It hosts no domain.
_Avoid_: Worker service, job runner

**Public Delivery**:
The deployable that serves published sites to visitors. It hosts no domain.
_Avoid_: Delivery on its own (it also means notification delivery), CDN

**Authoring**:
The deployable that serves the authoring app, the single-page app that authors work in. It hosts no domain.
_Avoid_: Static-file host, frontend service

**Route fragment**:
The list of external routes that a deployable ships for Edge to publish.
_Avoid_: Route config, gateway rule

**Traffic class**:
A kind of traffic at Edge that shares one set of limits, timeouts and sizes.
_Avoid_: Profile, tier

**Listener**:
One of Edge's entry points, set apart by who can reach it and what traffic it carries, such as the external listener and the internal listener.
_Avoid_: Port, endpoint

**Parent repository**:
The repository that brings the sub-repositories together and records which commit of each belongs to the tested set.
_Avoid_: Umbrella repository

**Sub-repository**:
The repository of one deployable, of the shared contracts or of the shared service library.
_Avoid_: Component repository, module

**Operator**:
A person who installs and runs an installation of Contelys: the SaaS team, or a customer's IT for a private installation. An operator acts through the installation's tools and operator commands, not through a role in an organization.
_Avoid_: Admin (a role on an organization), administrator

### Access

**Identity provider**:
The product that keeps credentials and login sessions. Identity is the domain built around it, not the product.
_Avoid_: Identity for the product

**Principal**:
The application's own identity for one person, under an identifier that is never reused.
_Avoid_: User ID, account, subject

**Subject**:
The identity provider's identifier for one of its accounts, unique only together with its issuer.
_Avoid_: Principal, user ID

**Admission**:
Identity's decision, made for each request, that the caller's principal may use the application now.
_Avoid_: Authorization, commit admission

**Session**:
Identity's record that a browser is signed in as a principal.
_Avoid_: Login session, token

**Editing session**:
Collaboration's record that a principal is connected to a page for real-time editing.
_Avoid_: Session on its own, live session, connection

**Credential**:
What a caller presents at Edge to prove who it is.
_Avoid_: Bearer, token on its own

**Internal token**:
A short-lived signed statement of who is calling, issued by Identity once a caller is authenticated and verified by every domain service that receives it.
_Avoid_: Session token, access token

**Workload token**:
A short-lived token that Identity issues to a deployable for a call made with no user, limited to one target deployable and to the operations that caller may perform.
_Avoid_: Service token, machine token

**Limit key**:
An opaque identifier of an authenticated caller, issued by Identity, by which Edge counts that caller's rate limit.
_Avoid_: Rate-limit ID, user ID, principal ID

**Strict revocation**:
A revocation that is complete only when no protected write under the revoked authority can still commit.
_Avoid_: Hard revocation, instant revocation

**Authority version**:
A counter that an authority raises with every strict revocation, so that a decision made under a lower value can be refused.
_Avoid_: Epoch, generation

**Minimum authority version**:
The lowest authority version that a registered domain service still accepts for one principal or one membership.
_Avoid_: Floor, fence

**Write barrier**:
The check inside a domain service's commit that refuses a protected write made under a revoked authority version.
_Avoid_: Fence, commit admission, commit barrier

**Registered domain service**:
A domain service that holds protected writes, so that every authority installs its minimum authority versions there and waits for its acknowledgement.
_Avoid_: Participant, subscriber

### Organizations

**Organization**:
The body that owns projects and sites and that people belong to as members. No role reaches from one organization into another.
_Avoid_: Workspace, account, team

**Member**:
A principal that belongs to an organization. One principal can be a member of several organizations.
_Avoid_: User, collaborator

**Scope**:
An organization, a project or a site, as the thing a role is held on.
_Avoid_: Resource, root, node

**Role**:
What a member may do on a scope and on the scopes inside it: Viewer, Editor, Publisher or Admin, each including the one before, and Owner on an organization alone.
_Avoid_: Permission, binding, grant

**Invitation**:
An offer to the person behind one email address of one role on one scope of an organization.
_Avoid_: Invite link, invite token

**Project**:
The container, inside one **Organization**, of sites and of the content that they are built from. A project belongs to exactly one organization.
_Avoid_: Workspace, tenant, folder

**Project creation**:
Projects' durable record of one request to create a **Project**, from the moment the request is accepted until the project is activated or the creation is abandoned.
_Avoid_: Operation on its own, saga, workflow

**Project activation**:
Projects' decision that a pending **Project** is usable, taken once its scope, its quota and its content space are confirmed, and never reversed.
_Avoid_: Activation on its own (Publishing activates a release), provisioning

**Project abandonment**:
Projects’ final decision that a pending **Project** will not become usable. It ends the **Project creation**, not necessarily the work of releasing what was prepared for it.
_Avoid_: Cancellation, deletion, cleanup complete

### Messaging

**Event**:
A record of a fact that has happened in a domain, published to any number of subscribers.
_Avoid_: Message, worker event

**Event family**:
The events about one kind of thing in one domain, published on one topic and ordered by that thing's identifier.
_Avoid_: Event stream, and "topic" for the family itself

**Event Center**:
The domain that records every topic and subscription with its owning domain, applies each topic's configuration, and keeps the ledger of dead letters and replays.
_Avoid_: Event bus, broker, message center

**Subscription**:
One domain's named reading of one event family, with a consumer group, an inbox and dead letters of its own.
_Avoid_: Registration, consumer, listener

**Catalog**:
The topics and subscriptions that the domains declare, each with its owning domain, which Event Center applies and compares with what the brokers hold.
_Avoid_: Registry, topic list

**Dead letter**:
A record that a subscription could not read, set aside with its origin so that the records after it are not held up.
_Avoid_: Failed event, poison message, DLQ

**Replay**:
Handing one record of a topic to one subscription again, with its event's identity unchanged. An operator starts it in the subscribing domain, and Event Center records it.
_Avoid_: Redelivery, resend, republish

**Job**:
A unit of work requested by a domain and performed by exactly one worker.
_Avoid_: Task, command, worker event

**Worker class**:
A kind of job that has its own queue, concurrency limit and sandbox image.
_Avoid_: Job type, worker type

### Content

**Content space**:
Content's container for one project's content, owned by one **Organization**.
_Avoid_: Namespace, tenant, bucket

**Content object**:
A stable identity within a **Content space** that holds an ordered sequence of immutable **Content versions**.
_Avoid_: Item, document, file

**Content version**:
An immutable, verified set of bytes belonging to a **Content object** under an identifier that is never reused.
_Avoid_: Revision, snapshot, blob

**Upload session**:
Content's record of one transfer of bytes, which a **Domain** opens for one sender and which ends as a **Content version** or as nothing.
_Avoid_: Upload on its own, transfer ticket, multipart upload

**Hold**:
A claim placed by a **Domain** on a **Content version**. Content keeps a version for as long as at least one hold claims it, and collects its bytes after the last one is released.
_Avoid_: Lock, pin, retention policy

### Assets

**Asset**:
A **Project**'s lasting identity for page material, including replacement files that share one history of **Asset usage rights**. Originals that need independently active licenses are separate assets.
_Avoid_: Content object, upload

**Asset revision**:
An immutable authored state of an **Asset**, fixing its original **Content version** and rendering metadata. Its identity survives changes to the rights governing its use.
_Avoid_: Content version, rights version

**Asset variant**:
A rendition of an **Asset revision** for a particular size or format, distinct from the original.
_Avoid_: Revision, replacement

**Asset usage rights**:
The terms governing which material from an **Asset** may be used, for what purpose, where and for how long. The current terms apply to new requests, even for an older **Asset revision**.
_Avoid_: Project role, approval

**Asset approval**:
A Publisher’s affirmative review of a particular **Asset revision** and its selected outputs for one purpose under one version of its **Asset usage rights**.
_Avoid_: Rights declaration, upload completion, publication

### Components

**Component version**:
An immutable edition of a reusable page component in one **Project**, with its source and dependencies fixed. It exists whether or not it has been approved for use.
_Avoid_: Release, page revision

**Component certification**:
The recorded decision on whether one exact build of a **Component version** meets a particular policy for a stated use. Withdrawing an approval ends its eligibility without changing the original decision.
_Avoid_: Build success, publication

**Component catalog**:
The versions offered to authors in one **Project**, each under its active **Component certification** for the current policy. Absence from the component catalog does not by itself invalidate a saved reference.
_Avoid_: Catalog on its own (Event Center owns the **Catalog**), latest version

### Texts

**Reusable text**:
Wording, a template, or an ordered composition maintained once in a **Project** for use in more than one place.
_Avoid_: Page-local copy, Content object

**Text version**:
One immutable edition of a **Reusable text** in one language, with its dependencies fixed. A translated edition identifies the exact source edition it translates.
_Avoid_: Content version, page revision

**Text approval**:
A Publisher’s affirmative decision that one **Text version** may be used as output for a stated purpose. It is not approval of a language, a site, or every value a template could render.
_Avoid_: Save, translation complete, release

**Text placement**:
One use of a **Text version** at a particular place in a **Page snapshot**, with its language and template values fixed. A second use of the same wording is a separate placement.
_Avoid_: Text version, dependency on its own

**Publication input claim**:
Texts’ record that every use of a **Text version** rendered by one publication attempt had the required **Text approval** when admitted.
_Avoid_: Release, approval of a site, reusable permission

### Pages

**Page**:
An authored content unit inside one **Project**, independent of any site path or **Release**.
_Avoid_: Route, screen, document

**Page envelope**:
The versioned outer wrapper owned by Pages that preserves the editor's native data for one **Page revision**.
_Avoid_: Schema, page body

**Page revision**:
An immutable, sequentially numbered saved state of a **Page**, created only by an explicit save.
_Avoid_: Version, content version, release, draft

**Page snapshot**:
The sealed manifest of a **Page revision**, fixing its **Page envelope** bytes, metadata, rendering specification and exact dependency versions.
_Avoid_: Backup, export

**Save intent**:
Pages' durable record of one explicit save request, from acceptance through upload and pinning to commit or abort.
_Avoid_: Save job, save transaction, draft

**Checkpoint**:
A durable, repeatable boundary in Collaboration's editing history of a **Page** that an author can save as a **Page revision**.
_Avoid_: Cut (use **Cut** for change history), autosave, draft

**Private preview**:
A short-lived, non-executable static render of one **Page revision**, readable only by authorized **Members** of its **Project**.
_Avoid_: Draft preview, staging release

**Page fact**:
Pages' authoritative summary of one committed change to a **Page**, published for downstream projections.
_Avoid_: Search record, index document

**Change number**:
A per-**Page** counter that rises with every saved **Page revision** and every lifecycle transition of that **Page**.
_Avoid_: Revision (which rises only on saves), sequence

**Source branch**:
An identifier for one unbroken lineage of Pages' change history; a point-in-time restore starts a new one that is never reused.
_Avoid_: Generation, epoch

**Shard**:
One fixed partition of an **Organization**'s change history, determined by a **Page**'s identifier and never changing.
_Avoid_: Bucket, partition

**Position**:
The place of one **Page fact** within the ordered change history of one **Organization**, **Source branch** and **Shard**.
_Avoid_: Offset, sequence

**Cut**:
The highest committed **Position** of every **Shard** for an **Organization** on its current **Source branch** at one moment.
_Avoid_: Snapshot, watermark, collaboration cut

### Sites

**Site**:
A set of routes, navigation and settings in one **Project**, authored independently of another site that refers to the same **Page**.
_Avoid_: Project, hostname, release

**Site creation**:
Sites' lasting record of one approved request for a **Site**, including whether that site is ready for use. Repeating the request does not create another site.
_Avoid_: Registration on its own, site name

**Site route**:
A path in a **Site** that identifies a **Page** or redirects to another **Site route**. A route keeps its identity when its path changes.
_Avoid_: Page, route fragment

**Site revision**:
One saved state of a **Site**'s structure, including its routes, navigation and settings, but not the contents or revisions of its pages.
_Avoid_: Release, page revision

**Site snapshot**:
The fixed representation of one **Site revision**, independent of later edits to the site.
_Avoid_: Latest draft, page snapshot

**Site revision hold**:
Publishing's claim that Sites must keep a particular **Site snapshot** available. It does not protect a **Page revision** or **Content version**.
_Avoid_: Hold on its own (a claim on a **Content version**)

**Domain intent**:
The hostname an author intends to use for a **Site**. It is neither proof of control of the hostname nor a binding to the site.
_Avoid_: Bound domain, live hostname

### Notifications

**Notification**:
The record of what one event obliges Notifications to send, with its recipients and template inputs frozen.
_Avoid_: Intent, message

**Notification delivery**:
One notification on its way to one recipient through one channel.
_Avoid_: Delivery on its own, send

**Send attempt**:
One submission of a notification delivery to the mail server.
_Avoid_: Retry, try

**Uncertain send**:
A send attempt that ended without a reply from the mail server that decides whether it accepted the message.
_Avoid_: Failed send, lost email, unknown

### Search

**Search projection**:
Search's copy of what may be searched of one saved page, derived from Pages' facts and rebuildable from them.
_Avoid_: Index document, search record

**Index generation**:
One complete build of the search projections. One generation is active and serves queries.
_Avoid_: Index version, epoch

**Rebuild**:
Writing a new index generation from Pages' history while the active one keeps serving.
_Avoid_: Reindex, backfill

**Indexing acceptance**:
Search's durable record that it has received a change to a page.
_Avoid_: Indexed, processed

**Query visibility**:
The state in which a query on the active index generation finds a page at a given revision.
_Avoid_: Indexed, searchable

### Billing

**Plan**:
A named set of **Plan limits** and commercial capabilities offered to an **Organization**, published as immutable **Plan revisions**.
_Avoid_: Catalog, tier, subscription

**Plan revision**:
One immutable, versioned definition of a **Plan**'s limits and capabilities.
_Avoid_: Plan version, policy

**Plan binding**:
The current assignment of one **Plan revision** to one **Organization**, or the unbound state before any plan is assigned.
_Avoid_: Subscription, billing account, account

**Plan limit**:
The maximum quantity of a quota dimension that an **Organization**'s active **Plan revision** permits for new growth.
_Avoid_: Soft limit, cap

**Enforcement limit**:
The ceiling that used plus reserved capacity must fit within; normally equal to the **Plan limit**, and held above it during an over-limit downgrade so existing commitments stay intact while growth is refused.
_Avoid_: Hard limit, override

**Commercial eligibility**:
Billing Entitlements' decision on whether an **Organization**'s active **Plan binding** permits a capability, kept separate from resource **Role** authorization and capacity reservation.
_Avoid_: Permission, authorization, admission

**Quota reservation**:
A **Domain**'s durable, tentative claim on capacity before its business decision commits, which ends either settled into a **Quota allocation** or aborted.
_Avoid_: Participant, quota hold, lock

**Quota allocation**:
A settled, active capacity commitment bound to one owned resource such as a **Project** or a **Content version**, freed only by an **Allocation release**.
_Avoid_: Reservation, usage entry

**Allocation release**:
The durable return of one **Quota allocation**'s capacity once its underlying resource is permanently retired or collected.
_Avoid_: Release on its own (Publishing owns a **Release**), unhold

**Payment record**:
Billing Entitlements' durable record of one monetary payment in integer minor units with its currency and scale, whose outcome is pending, unknown, confirmed or definitively failed.
_Avoid_: Charge, receipt, transaction

**Refund record**:
Billing Entitlements' durable record of one monetary refund against a confirmed **Payment record**, in the same currency and scale.
_Avoid_: Credit, reversal

**Refund reservation**:
The portion of a confirmed **Payment record**'s refundable balance reserved by accepted, unresolved **Refund records** so concurrent or uncertain refunds cannot over-refund.
_Avoid_: Refund hold, lock

### Versions

**Publication candidate**:
A complete, private site build prepared for a publisher’s decision. Reviewing it does not make it a **Release**.
_Avoid_: Private preview (a single page revision), unpublished release

**Release**:
An immutable, published build of a site, owned by Publishing.
_Avoid_: Using "release" for a version of the product itself

**Delivery map**:
Publishing's projection that tells Public Delivery which release each hostname serves.
_Avoid_: Routing table, active pointer

**Product version**:
A set of deployables tested together and shipped under one version number.
_Avoid_: Release

**Version manifest**:
The list that pins the exact build of every deployable, and the version of the shared contracts, for one product version.
_Avoid_: Release manifest, lock file

**Tooling image**:
The image of one tested set that carries everything an installation needs besides the deployables' own images: the version manifest, the deployment code, the route fragments and the contracts.
_Avoid_: Installer, deploy bundle

**Configuration revision**:
One identified state of the desired configuration.
_Avoid_: Release, config version

**Test baseline**:
The exact version of a third-party product that a deployable is verified against, and the only version of that product that can be approved for production.
_Avoid_: Supported version, target version, reference version
