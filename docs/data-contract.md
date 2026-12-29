# Aevum Data Contract

Status: **Canonical v4**  
Contract version: **4.3.0**  
Effective: 2026-12-28 (4.2.0, 4.1.0, 4.0.0, 3.4.0, 3.3.0, 3.2.0, 3.1.0, 3.0.0, 2.1.0 and 2.0.0: 2026-12-28, 1.1.0: 2026-12-27, 1.0.0: 2026-08-29)  
Tracks: [AEV-004](https://github.com/HybridCloudWorks/Proj-App_Aevum/issues/138)

This document is the authoritative persistence contract shared by the
Apple app, Firebase Security Rules, indexes, and backend processors. New fields or paths
must be added here before production code depends on them. Breaking changes
require a new major contract version and an explicit migration.

**Version 4.3.0** adds `family_comments`, `family_reports` and `users/{uid}/blocked`.

**Version 4.2.0** adds `repairOf`: a media item that is a repaired copy of another one.

**Version 4.1.0** adds `family_successions`: the owner names a relative who can take the
archive over after a long silence.

**Version 4.0.0** lets the owner hide a person or a media item. Every one of them must
have `hidden` now, and relatives have to ask for `hidden == false`, so older clients
can't show relatives anything. A record from before has no `hidden` and only the owner
sees it until they save it again.

**Version 3.4.0** lets an original be a recording (`audio/mp4`), described by `sound`.

**Version 3.3.0** adds `record` to a media item, which makes it a page of a document.

**Version 3.2.0** adds `faces` to a photo: where somebody's face is, and who they are.

**Version 3.1.0** adds places and life events: `birthPlace`, `deathPlace` and `events` on a
person, and `place` on a photo. All are optional, so nothing stored before changes.

**Version 3.0.0** limits how much a family can store. A `media_items` reservation must
say how large its one file is (`bytes`, `fileName`) and count it in the new
`family_usage` in the same batch, so older clients can no longer add photos. Profile
images and member photos, which no family would count, can no longer be added; what is
there stays readable and can be deleted. Photos stored before this version have no
`bytes` and don't count.

**Version 2.1.0** defines what a family has paid for: `family_entitlements` gets its
fields, and `purchase_claims` and `app_store_subscriptions` are new. Nothing that was
stored before changes.

**Version 2.0.0** retires the cloud AI features: the `ai_tasks` collection, the
`ai-processing/` Storage path, and the AI requests on a media item. Only
the removed website and Flutter code referred to them.

## Conventions

- Firestore identifiers are document IDs and are immutable.
- All timestamps are Firestore timestamps in UTC. Clients may propose
  `updatedAt`; trusted services own processing timestamps.
- `createdAt`, `createdBy`, `familyId`, `ownerId`, `userId`,
  `uploadedBy`, and storage object identity are immutable after creation unless
  a migration or this document explicitly says otherwise.
- Authentication and genealogical identity are separate. A
  `family_members` document never grants access.
- Application authorization comes from Firebase Auth, the server-controlled
  `admin` custom claim, and family collaborator membership.
- Undeclared Firestore collections and Storage paths are denied.

## Roles and access

| Principal | Source | Scope |
| --- | --- | --- |
| Admin | Firebase Auth custom claim `admin == true` | Operational access defined by Rules; never a user-editable profile field |
| Owner | `families/{familyId}.ownerId` | Full family management; must remain an active collaborator |
| Editor | Active `families/{familyId}/collaborators/{uid}` with role `editor` | Family content create/update/delete |
| Viewer | Active collaborator with role `viewer` | Family content read |
| Genealogical person | `family_members/{personId}` | Heritage data only; grants no authentication or authorization |

## Firestore entities

### `users/{uid}`

One authenticated-user profile.

| Field | Type | Required | Mutation |
| --- | --- | --- | --- |
| `uid` | string | yes | Immutable; equals document ID and Auth UID |
| `displayName` | string | no | Owner editable |
| `email` | string | no | Owner editable display copy; Auth remains authoritative |
| `photoUrl` | string | no | Owner editable |
| `createdAt` | timestamp | yes | Immutable |
| `updatedAt` | timestamp | yes | Owner editable |

Client documents must not contain `admin`, `role`, `roles`, or `claims`.

### `families/{familyId}`

Authorization root and family metadata.

| Field | Type | Required | Mutation |
| --- | --- | --- | --- |
| `ownerId` | UID | yes | Changes only through an ownership handover |
| `ownerName` | string | no | Owner editable display name of the owner |
| `createdBy` | UID | yes | Immutable; equals creator |
| `collaboratorIds` | UID[] | yes | Membership cache; includes owner. Changed by the owner, by accepting an invitation, or by leaving |
| `name` | string | yes | Owner/editor editable |
| `description` | string | no | Owner/editor editable |
| `memberCount` | number | no | Owner/editor editable; not used by the iPhone app |
| `createdAt` | timestamp | yes | Immutable |
| `updatedAt` | timestamp | yes | Owner/editor editable |

Clients cannot write any other field here. In particular, what a family has paid
for lives in `family_entitlements`, so nobody can grant it from a phone.

**Ownership handover.** The owner may pass the archive to an active collaborator.
One batch must change `ownerId`, delete the new owner's collaborator document
and create an active `editor` document for the old owner.

### `families/{familyId}/collaborators/{uid}`

Authenticated application membership. Document ID and `userId` are the same
Auth UID.

| Field | Type | Required | Mutation |
| --- | --- | --- | --- |
| `userId` | UID | yes | Immutable |
| `displayName` | string, up to 100 characters | no | Set by the person when they join |
| `invitationId` | invitation code | when joined by invitation | Set once |
| `role` | `editor` or `viewer` | yes | Owner/admin managed |
| `status` | `active`, `invited`, or `revoked` | yes | Owner/admin managed |
| `invitedBy` | UID | yes | Immutable |
| `createdAt` | timestamp | yes | Immutable |
| `updatedAt` | timestamp | yes | Owner/admin managed |

Only active entries appear in the parent `collaboratorIds` cache. Membership
updates must keep both records consistent atomically. Everyone in the family can
read these entries, so everyone can see who has access. A collaborator may leave
by removing their own entry and their UID in one batch.

### `family_invitations/{code}`

A single-use invitation to one family. The document ID is the secret: 16
characters from `0-9A-Z` without `I`, `L`, `O` and `U`, chosen at random.

| Field | Type | Required | Mutation |
| --- | --- | --- | --- |
| `familyId` | document ID | yes | Immutable |
| `familyName` | string | yes | Immutable; equals the family's name when created |
| `role` | `editor` or `viewer` | yes | Immutable |
| `status` | `pending` or `accepted` | yes | Changed once, by the person who accepts |
| `createdBy` | UID | yes | Immutable; the owner |
| `createdAt` | timestamp | yes | Immutable; server time |
| `expiresAt` | timestamp | yes | Immutable; at most 8 days after creation |
| `acceptedBy` / `acceptedAt` | UID / timestamp | after acceptance | Set once |

Only the owner can create, list and delete invitations. A signed-in person who
has the code can read it while it is pending. Accepting is one batch: the
invitation becomes `accepted`, the person's UID is appended to
`collaboratorIds`, and their collaborator document is created with the role from
the invitation. Deleting an invitation withdraws it.

### `family_entitlements/{familyId}`

What a family has paid for. Everybody in the family can read it. Only the server
writes it, and the owner may delete it together with the archive. A missing document
means that nobody has paid, and so does an `expiresAt` in the past: compare it with
the time, because nothing runs at the moment a plan ends.

| Field | Type | Meaning |
| --- | --- | --- |
| `plan` | `family` | The only plan there is |
| `expiresAt` | timestamp | Paid until then, including Apple's grace period after a failed payment |
| `renews` | boolean | False once the payer has canceled |
| `payerId` | UID | Who pays. Any member of the family may |
| `productId` | string | The App Store product |
| `updatedAt` | timestamp | Server time |

When two people pay for one family, the plan that lasts longest is shown.

### `family_comments/{commentId}`

What somebody in the family says about a media item or a person. Viewers may comment too.

| Field | Type | Mutation |
| --- | --- | --- |
| `familyId`, `createdBy`, `createdAt` | ID, UID, server time | Immutable |
| `aboutKind` | `item` or `person` | Immutable. A record is meant by its first page |
| `aboutId` | document ID | Immutable; must exist in the same family |
| `text` | string, 1 to 2,000 characters | Immutable |
| `hidden` | boolean, required | Always the same as on its subject. Only the owner changes it |

The author and the owner may delete a comment. Whoever may edit deletes the ones whose
subject is gone. Hiding something hides its comments first.

### `family_reports/{reportId}`

Something a relative wants the owner to look at. Only the owner, the reporter and a
platform admin can read or delete it, and nobody changes it.

Fields: `familyId`, `kind` (`item`, `person` or `comment`), `targetId`, `reason`
(`hurtful`, `private`, `untrue` or `other`), `note` (up to 500 characters),
`reportedBy` and `createdAt`.

### `users/{uid}/blocked/{memberId}`

Whom this person doesn't want to hear from; only they can read it. Holds `createdAt`.
The app leaves out what a blocked relative says or adds. The Rules don't, because the
rest of the family still sees it.

### `family_successions/{familyId}`

Who gets the archive after its owner has been silent for long. Only the owner and that
relative can read it. A missing document means that nobody was named.

| Field | Type | Mutation |
| --- | --- | --- |
| `heirId` | UID | Set by the owner; somebody else in the family |
| `silenceDays` | 180, 365 or 730 | Set by the owner |
| `lastSeenAt` | timestamp | Server time, written whenever the owner opens the app, at most once a day |
| `askedAt` | timestamp or null | Server time, set by the relative; the owner showing up clears it |

1. After `silenceDays` without the owner, the relative may set `askedAt`.
2. Thirty days after that, if the owner still hasn't shown up, the relative takes over in
   one batch: `ownerId` becomes theirs, their collaborator document goes, the old owner
   gets one as an editor, and this document is deleted.

The Rules compare server times, so no scheduled job is needed and a changed clock on a
phone does nothing. The old owner keeps their access. A handover and deleting the
archive delete this document too.

### `family_usage/{familyId}`

How much of its space a family uses. Everybody in the family can read it. Whoever may
add photos changes it, and only together with the photo it is about. A missing document
means zero.

| Field | Type | Meaning |
| --- | --- | --- |
| `bytes` | integer | The sizes of all originals together. Derivatives and archived copies don't count |
| `mediaId` | media ID | The photo that changed the count last |
| `updatedAt` | timestamp | Server time |

| Family | Limit |
| --- | --- |
| Free | 1 GB (1,000,000,000 bytes), about 250 photos of 4 MB |
| With an active plan | 25 GB (25,000,000,000 bytes), about 6,250 photos |

The limits are `freeBytes` and `planBytes` in `firestore.rules`, and `StorageAllowance`
in the app. A test fails when they differ.

- **Adding** is one batch: the `media_items` reservation, and `bytes` raised by exactly
  its `bytes`. The Rules refuse it when the result is over the limit, so two relatives
  adding at once can't pass it together. A batch adds one photo.
- **Deleting** is one batch too: the record goes, and `bytes` drops by exactly its
  `bytes`. The `media-record-cleanup` function then removes every file of that photo, so
  space never comes back for a photo that is still there.
- **After a plan ends** a family can be over its limit. It keeps everything, can read,
  edit and delete, and can't add.
- The owner may delete the count once it is zero, together with the archive. While a
  count exists, no family can be created with that ID.

### `purchase_claims/{claimId}`

How the app hands in a purchase. A member of the family creates it, and the server
checks Apple's signature, answers in the same document and removes the signed
purchase. The person who paid can read and delete their own claims.

| Field | Type | Mutation |
| --- | --- | --- |
| `familyId` | document ID | Immutable; the payer must be in this family |
| `payerId` | UID | Immutable; equals the creator |
| `signedTransaction` | string, up to 20,000 characters | Set once by the client; removed by the server |
| `status` | `pending`, then `recorded` or `refused` | Changed once, by the server |
| `reason` | `not_verified`, `not_a_plan`, `not_in_family` or `other_family` | Set by the server with `refused` |
| `createdAt` | timestamp | Immutable; server time |

### `app_store_subscriptions/{originalTransactionId}`

The server's own record of each subscription and the one family it pays for. Closed
to every client. `family_entitlements` is always worked out from these records.

Fields: `familyId`, `payerId`, `productId`, `environment` (`Production` or
`Sandbox`), `transactionId`, `purchasedAt`, `signedAt`, `endsAt`, `renews`,
`revoked` and `updatedAt`. It holds no name, address, price or card detail; Apple
does not share those.

One subscription pays for one family. The app attaches a UUID made from the family's
ID to each purchase, and a purchase that carries one family's UUID is refused for
another. The payer can move their plan to another family they are in. After an archive
is deleted its subscription can pay for a new one, and the record goes once the plan
has ended.

### `family_members/{personId}`

A genealogical person belonging to one family. This entity never authorizes a
user.

Required identity fields are `familyId`, `createdBy`, `createdAt`, and
`updatedAt`. `familyId`, `createdBy`, and `createdAt` are immutable. Content:

| Field | Type | Meaning |
| --- | --- | --- |
| `name` | string | Full name as the family says it |
| `birthDate` / `deathDate` | string or null | `YYYY`, `YYYY-MM` or `YYYY-MM-DD`, because old dates are often incomplete |
| `isDeceased` | boolean | True when the person has died, with or without a known date |
| `biography` | string | Free text |
| `birthPlace` / `deathPlace` | place or null | Where |
| `events` | event[] | `{ id, title, date, place }`. `date` is written like `birthDate` or null, `place` is a place or null |
| `parentIds` | person ID[] | The only stored parent-child link; children are derived from it |
| `spouseIds` | person ID[] | Stored on both people in one batch |
| `photoMediaId` | media ID or null | The media item used as this person's picture |
| `hidden` | boolean, required | True when only the owner can see this person. Only the owner changes it |

A **place** is `{ name, latitude, longitude }`. The name is what the family calls it. Both
numbers are null for a place that is on no map.

**Hiding** a person hides every record and recording about them, and every photo in which
nobody else is named, before the person's own record. Links to them stay on other people
as an ID that relatives can't look up. Showing the person again shows only the person.
Whoever owns the archive sees everything, so a new owner does too.

Relationships are links between people, never labels such as "Father", because a
label is only true from one person's point of view. `role` and `childIds` from
earlier clients are ignored by the iPhone app.

### `media_items/{mediaId}`

Canonical record for one client upload and all derivatives.

| Field | Type | Required | Mutation |
| --- | --- | --- | --- |
| `familyId` | document ID | yes | Immutable |
| `createdBy` / `uploadedBy` | UID | yes | Immutable and equal to reserving uploader |
| `status` | state | yes | State-machine controlled |
| `fileName` | string, up to 100 characters | yes | Immutable. The only file that may be uploaded for this record |
| `bytes` | integer, 1 to 10 MiB | yes | Immutable. Exactly the size of that file; counted in `family_usage` |
| `aiStatus` | `waiting` | yes | Reserved. Set to `waiting` when created and never changed by a client |
| `storage.originalPath` | string | after upload | Set once during finalization |
| `storage.displayPath` | string | after processing | Trusted processor only |
| `storage.thumbnailPath` | string | after processing | Trusted processor only |
| `memberIds` / `albumIds` | ID[] | no | Owner/editor editable |
| `hidden` | boolean | yes | True when only the owner can see it. Only the owner changes it |
| `repairOf` | media ID | no | Set once. This is a repaired copy of that item, shown only with it, hidden like it and deleted before it. `memberIds` stays empty |
| `sound` | `{ seconds, photoId }` | no | Immutable. Missing on a picture. `photoId` is the photo the story is about, or null |
| `record` | `{ id, kind, page }` or null | no | Owner/editor editable. Missing on a photo |
| `faces` | face[] | no | Owner/editor editable |
| `title`, `description`, `tags`, `date`, `place` | content | no | Owner/editor editable |
| `createdAt` | timestamp | yes | Immutable |
| `updatedAt` | timestamp | yes | Updated with transitions |

A **face** is `{ personId, x, y, width, height }`, as parts of the picture's width and
height from the top left. The person is in `memberIds` too. It is a place in a picture and
not a face print: nothing about what a face looks like may be stored.

A **document** is every media item with the same `record.id`, in the order of `record.page`,
which counts from 1. `kind` is `birth`, `marriage`, `death`, `census`, `military`, `travel`,
`letter` or `other`. Title, date, place and people are the same on every page, and the text
is on the first. Pages count towards the family's space like photos.

Client lifecycle: `uploading -> uploaded | upload_failed`. A record counts from the moment
it is reserved, so the app deletes its own reservations that were cut off an hour or more ago. Trusted preservation
moves uploaded media to `processed` and writes immutable derivative/archive
provenance. Processors must be idempotent by media ID plus source generation.

### `albums/{albumId}`

Family-scoped grouping. Required identity fields are `familyId`, `createdBy`,
`createdAt`, and `updatedAt`; identity fields are immutable. Album membership
references `media_items` IDs in the same family.

### `audit_events/{eventId}`

Append-only backend provenance. Required fields: `eventType`, `actorType`,
`actorId`, `occurredAt`, `targetType`, `targetId`, and non-secret
`metadata`. Clients cannot write this collection; only admins may read it.

## Canonical Storage paths

| Purpose | Path | Client behavior |
| --- | --- | --- |
| Profile image (retired) | `users/{uid}/profile/{fileName}` | Owner reads and deletes; nobody adds |
| Original media | `families/{familyId}/media/{mediaId}/original/{fileName}` | The person who reserved the record creates it once, with the reserved name and size |
| Derivatives | `families/{familyId}/media/{mediaId}/derived/{generation}/{fileName}` | Readable like its media item; trusted processor writes |
| Member photo (retired) | `families/{familyId}/members/{personId}/{fileName}` | Family reads, editor deletes; nobody adds |
| Managed assets | `public/{path}` | Authenticated read; admin write |

Client uploads are limited to JPEG, PNG, TIFF, WebP, HEIC and HEIF pictures and AAC
recordings in an MPEG-4 file (`audio/mp4`), and to 10 MiB. A recording is archived like a
picture and gets no derivatives. Original objects are immutable. The Firebase Storage original path is
the client upload front door; the archive bucket holds exact source generations,
and Firebase Storage holds display/thumbnail derivatives. The legacy gallery
bucket receives no new application dependencies.

Deleting an original is how a photo is removed for good: the client deletes the
original object and then the media record, and the `media-cleanup` function
removes every derivative and every archived version of it. Deleting the record alone
has the same effect, through `media-record-cleanup`.

Google lets one Storage decision read at most two Firestore documents and refuses the
request when it needs more. The emulator doesn't, so `storage-limits.cjs` counts them.

## Change process

1. Propose the contract change and compatibility/migration impact here.
2. Update clients, Rules, indexes, processors, and tests in the same rollout.
3. Add an emulator test for each allowed behavior and its cross-user or
   cross-family denial.
4. Deploy additive changes before writers; remove old fields only after readers
   and stored data have migrated.

## Enforcement references

This contract is referenced by `firestore.rules`, `storage.rules`, and
`tests/firebase/security-rules.cjs`, `tests/firebase/membership-rules.cjs` and
`tests/firebase/storage-limits.cjs`. Those executable artifacts remain the source
of truth for currently enforced behavior; any mismatch is a release blocker.
