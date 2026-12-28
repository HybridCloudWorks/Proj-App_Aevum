# Aevum for iPhone, iPad and Apple Vision Pro

One SwiftUI app for iOS, iPadOS and visionOS 27 and later. One family's photos, people and stories, shared only with the
relatives its owner invites. The server is the Firebase project described in
[docs/data-contract.md](../docs/data-contract.md).

## What works

- Sign in with Apple, sign out, and deleting the account from inside the app
- Start a family archive, or join one with a single-use invitation code
- A home screen with a photo for today, the family at a glance and what was added last
- One search across people, stories, captions, months and years
- A family tree with parents, partners, children, brothers and sisters, dates that may be incomplete,
  and stories
- Comments on photos, records, stories and people, and a page with what relatives added lately
- Reporting: anybody can report something to the owner, and block a relative so that nothing they add shows
- Repair: brings back faded, dusty or soft photos on the device, as a second copy. The original never changes
- Stories written on the device by Apple Intelligence from what the archive knows about somebody. Each sentence has
  to rest on those facts, a relative checks it, and what the family wrote stays
- Hiding: the owner can keep a person, photo, record or story to themselves. The server refuses it to everybody
  else, also in the export a relative makes
- Passing the archive on: the owner names a relative, who can take over after a long silence and thirty days' notice.
  Opening the app stops it, and the server keeps the times
- A lock with Face ID, Touch ID or Optic ID, off until somebody turns it on
- Voice stories: a relative records one, about a person or a photo. The device can write down what is said
- Records: certificates, letters and other papers, scanned or from photos, with as many pages as they have. The
  device can read the words on them, which makes them searchable
- Faces: the device finds where each one is and somebody in the family says who it is. The app never compares
  faces and stores nothing about what they look like, only where they are in the photo
- What happened in somebody's life, in order, with the places where it happened
- A map of where the family was born, lived and took photos. Looking a place up sends the words typed for it to
  Apple Maps, and a photo's own location is only used when somebody asks for it
- Photos with captions, dates, places, stories and the people in them. Originals are kept byte for byte up to
  10 MB; larger files and other formats are converted to JPEG
- Roles: the owner, relatives who can add and edit, and relatives who can look
- Handing the archive to another relative
- A family plan, paid through the App Store: one person pays and everybody in the family has it
- Space for photos: 1 GB for free and 25 GB with the plan. Nothing is deleted when a plan ends

- Exporting the whole archive to a folder: every original, a page to look through on any computer, and the
  tree as a GEDCOM file. The owner and relatives who can edit can do it, with or without a plan

Not here yet: videos, uploads and exports that continue in the background, and AI descriptions.

## Devices

One target, native on each platform. Screens go by the room they have and never by the model.

| Device | What is different |
| :-- | :-- |
| iPhone | The tree or the list, one at a time |
| iPhone Duo | Closed it behaves like an iPhone. Open, the list stands beside the tree and a photo beside its story, on either side of the fold |
| iPad, any size or window | Like an open iPhone Duo |
| Apple Vision Pro | The same side-by-side layouts on glass, with highlights where the person looks |

Light and dark are Apple's own, and follow the device: the app only uses the system's colors and materials.

Every iPhone and iPad that runs version 27 is supported. That starts at iPhone 11, iPad (9th generation),
iPad mini (6th generation), iPad Air (4th generation), 11-inch iPad Pro (2nd generation) and 12.9-inch
iPad Pro (4th generation).

**Vision Pro and Firestore.** Google ships its Firestore library for visionOS as source code only. To
build for Vision Pro, quit Xcode and open the project with
`open --env FIREBASE_SOURCE_FIRESTORE=1 Aevum.xcodeproj`. The first build is slow. Google calls visionOS
support community-maintained.

## Build it

You need Xcode 27.2 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cd ios
xcodegen generate
open Aevum.xcodeproj
```

`project.yml` is the source of truth and the `.xcodeproj` is not committed. To run on a phone, choose
your team under Signing & Capabilities.

To look around without an account, add `-demo` to the scheme's launch arguments. It opens a made-up
family that lives in memory.

## How it is put together

| Folder | What it holds |
| :-- | :-- |
| `Aevum/Domain` | People, photos, invitations, the family graph and the tree drawing. No Google and no screens |
| `Aevum/Backend` | `ArchiveBackend`, the one protocol the app talks to, with a Firebase and an in-memory version |
| `Aevum/App` | Who is signed in, the open family, purchases, and the photo cache |
| `Aevum/Features` | Screens |

Firebase is imported in `FirebaseBackend.swift` and nowhere else. The app has no analytics, crash
reporting or advertising code.

## The family plan

Apple takes the payment and signs a receipt. `Purchases.swift` hands that receipt to the server, which checks
the signature and records which family it pays for
([`family-plans`](../infrastructure/src/functions/family-plans/main.py)). The app never decides by itself that
somebody has paid, and a purchase stays open with Apple until the server has it, so a lost connection loses
nothing.

The Sharing screen shows the plan once it is for sale in App Store Connect, and nothing about it before.

`AevumTests/Aevum.storekit` is Xcode's local test store. Its prices are examples. To try buying in Xcode, choose
it under Edit Scheme, Run, Options, StoreKit Configuration, and add `-demo` to the launch arguments: the real
server refuses purchases that Apple didn't sign.

## Tests

[`ios.yml`](../.github/workflows/ios.yml) runs on every change to this folder or to the security rules:

- unit tests and screenshots of each screen on an iPhone, an iPhone Duo, two sizes of iPad and an Apple
  Vision Pro simulator
- `PurchaseTests`: buying, a lost connection, moving and ending a plan with the real StoreKit, against
  Xcode's local test store. Nobody is charged
- `EmulatorJourneyTests`, on iPhone: the real Firebase code against the real security rules
  in Google's emulators, with two people sharing one archive

Vision Pro is tested in two parts. The quick one leaves Firebase out (`project-without-firebase.yml`) and
runs the unit tests and screenshots. `vision-firebase.yml` builds the complete app and runs
`EmulatorJourneyTests` there. Its first build takes hours.

The iPhone Duo simulator starts closed, and Xcode 27.2 has no supported way to open it from a script. So CI
only sees the outer display. Look at the open and half-folded phone by hand in Xcode's Device Hub. The iPad
mini run covers the same wide layout at a similar size.

## Before a real phone can use it

The first-time setup, the backend deployment and TestFlight are in
[docs/release/releasing.md](../docs/release/releasing.md).
