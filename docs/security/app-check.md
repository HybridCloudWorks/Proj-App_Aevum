# Firebase App Check Rollout

Status: Private Beta hardening
Applies to: the Aevum Apple app, Firestore, Storage, and supported Firebase backends

## Goal

App Check adds application/device attestation on top of Firebase Authentication and Security Rules. It does not replace either boundary.

Aevum initializes App Check before normal Firebase service use:

- Apple debug: App Check debug provider.
- Apple release: App Attest.

## Apple configuration

1. Register each iOS/macOS Firebase app with App Check.
2. Configure App Attest for production.
3. For local/debug builds, register the App Check debug token in Firebase Console.
4. Treat debug tokens as secrets. Never commit them.

## Safe enforcement sequence

Do not enable enforcement immediately after shipping client initialization.

1. Deploy App Check-capable clients first.
2. Observe Firebase App Check metrics for legitimate app traffic.
3. Confirm current supported app versions obtain valid tokens.
4. Confirm background functions/admin SDK workloads are unaffected; trusted server SDKs use their server-side trust/IAM path.
5. Investigate unknown/invalid traffic before enforcement.
6. Enable enforcement one Firebase product at a time, starting with the highest-value data surfaces such as Firestore and Storage.
7. Monitor errors and invalid-token metrics after each enforcement change.
8. Keep a documented rollback procedure in case a legitimate production client version cannot attest.

Only enable enforcement for products shown as supported in the current Firebase App Check console/documentation.

## Release validation

Before Private Beta exit:

- iOS release build obtains App Attest tokens;
- debug environments use registered debug tokens where required;
- Firestore and Storage still enforce family Security Rules independently;
- invalid/unattested test clients are rejected after enforcement is enabled;
- App Check failures are observable in Firebase metrics/logging;
- no App Check secret/debug token is committed to Git.

## References

- https://firebase.google.com/docs/app-check/ios/app-attest-provider
