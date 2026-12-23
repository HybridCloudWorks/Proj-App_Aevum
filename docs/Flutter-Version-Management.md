# FVM setup for this repo

This project targets Flutter `3.47.9` (Dart 3.13.7). Use FVM to install and use the correct SDK locally.

Windows steps:

1. Install FVM (requires Dart or Flutter SDK already available):

```powershell
dart pub global activate fvm
```

2. Install and select Flutter 3.47.9 for the project:

```powershell
fvm install 3.47.9
fvm use 3.47.9 --force
```

3. Run `pub get` for the mobile app:

```powershell
cd apps/mobile
fvm flutter pub get --no-example
```

Notes:
- If you prefer global Flutter, ensure it's at `3.47.9`.
- If you cannot install FVM, you can relax the SDK constraint in `apps/mobile/pubspec.yaml` (not recommended).

CI uses the same version. It is written in `.github/workflows/validation.yml`, in `.fvmrc` and in
`scripts/setup_fvm.ps1`; move them together, then run `flutter pub get` in `apps/mobile` and commit
`pubspec.lock`.

`apps/mobile/pubspec.yaml` also keeps Flutter below 3.50, so Dependabot resolves packages with the
same version as CI. Flutter 3.50 refuses this project's Android build tools: it needs Gradle 9.3.1,
Android Gradle Plugin 9.1.1 and Kotlin 2.4.10 or newer. Upgrade those first, then raise the limit.
