# Aevum

A private family archive for iPhone, iPad and Apple Vision Pro. A family keeps its photos, stories and tree
in one place, shared only with the people its owner invites.

Aevum is not released yet. What has to be proven first is in the
[release checklist](docs/release/private-beta-checklist.md).

| Path | What it is |
| :-- | :-- |
| [`ios/`](ios/README.md) | The app: SwiftUI for iOS, iPadOS and visionOS 27 |
| [`firestore.rules`](firestore.rules), [`storage.rules`](storage.rules) | Who can read and change what |
| [`infrastructure/`](infrastructure/README.md) | Google Cloud resources in Terraform, and two Python functions |
| [`tests/firebase/`](tests/firebase) | Tests of the rules against Google's emulators |
| [`docs/data-contract.md`](docs/data-contract.md) | Every field and storage path, and who may write it |

The server is the Firebase project `aevum-heritage`.

## Checks

Every pull request runs [PR Validation](.github/workflows/validation.yml): the Firebase rules in an emulator,
both functions, and both Terraform folders. A change to the app or the rules also runs
[iOS](.github/workflows/ios.yml), which tests the app on five kinds of simulator. A change to the Firebase
code also runs [Vision Pro with Firebase](.github/workflows/vision-firebase.yml).

## More

- [Releasing](docs/release/releasing.md): deploying the backend and sending the app to TestFlight
- [App Check](docs/security/app-check.md)
- [Terraform state and apply policy](docs/infrastructure/terraform-state.md)
- [Dependencies](docs/infrastructure/dependency-management.md)
- [Later work](https://github.com/HybridCloudWorks/Proj-App_Aevum/issues/280)

The first website and the Flutter app were removed in December 2026. They are in the Git history.

## License

All rights reserved. See [LICENSE](LICENSE).
