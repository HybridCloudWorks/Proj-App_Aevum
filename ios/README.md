# Aevum for iPhone and iPad

A SwiftUI app for iOS 27 and later. One family's photos, people and stories, shared only with the
relatives its owner invites. The server is the Firebase project described in
[docs/data-contract.md](../docs/data-contract.md).

## What works

- Sign in with Apple, sign out, and deleting the account from inside the app
- Start a family archive, or join one with a single-use invitation code
- A family tree with parents, partners, children, brothers and sisters, dates that may be incomplete,
  and stories
- Photos with captions, dates, stories and the people in them. Originals are kept byte for byte up to
  10 MB; larger files and other formats are converted to JPEG
- Roles: the owner, relatives who can add and edit, and relatives who can look
- Handing the archive to another relative

Not here yet: payment and storage limits, exporting a whole archive, videos, uploads that continue in
the background, and AI descriptions.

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
| `Aevum/App` | Who is signed in, the open family, and the photo cache |
| `Aevum/Features` | Screens |

Firebase is imported in `FirebaseBackend.swift` and nowhere else. The app has no analytics, crash
reporting or advertising code.

## Tests

[`ios.yml`](../.github/workflows/ios.yml) runs on every change to this folder or to the security rules:

- unit tests on an iPhone and an iPad simulator, and screenshots of each screen
- `EmulatorJourneyTests`: the real Firebase code against the real security rules in Google's emulators,
  with two people sharing one archive

## Before a real phone can use it

1. In the Firebase console for the project: turn on **Sign in with Apple** under Authentication, and
   give it the Apple key it asks for. Without the key, deleting an account can't revoke Apple's token.
2. Deploy the rules and indexes in this repository. Older rules refuse invitations.
3. Apply the Terraform in `infrastructure/computeless`, which adds `media-cleanup`. Without it, a
   deleted photo's smaller copies and archived copy stay in storage.
4. In the Apple developer account: register the bundle ID `app.aevum.aevumNative` with Sign in with
   Apple and App Attest.
