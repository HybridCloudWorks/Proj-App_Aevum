# Aevum Private Beta Release Checklist

This checklist separates implementation status from validation status. A merged implementation is not considered release-validated until its required runtime checks have executed successfully.

## Implemented in repository

- [x] Canonical family, collaborator, genealogy, media and album data contract
- [x] Firestore and Storage authorization rules aligned to the canonical contract
- [x] Canonical media reservation, upload, preservation, derivative, archive and deletion flow
- [x] Sign in with Apple, account deletion and ownership handover in the Apple app
- [x] App Check initialization in the Apple app
- [x] Family plan: purchase, server-side verification, renewal, refund and expiry
- [x] Terraform validation job defined
- [x] Executable Firebase Firestore and Storage Rules test suite
- [x] Apple app tested on iPhone, iPhone Duo (closed), iPad and Vision Pro simulators

## Validation required before external beta release

- [x] GitHub Actions registers and executes repository workflows
- [x] App tests, rules tests, function tests and Terraform validation all pass in CI
- [ ] Sign in with Apple validated on real provider configuration and devices
- [ ] Open and half-folded iPhone Duo checked by hand in Xcode's Device Hub or on a device
- [ ] Firebase App Check valid-client metrics observed before enforcement is enabled
- [x] Firebase Security Rules emulator suite passes
- [ ] End-to-end family isolation and collaborator RBAC validated
- [ ] End-to-end media upload -> preservation -> metadata -> derivative -> reload flow validated
- [ ] Golden beta journey passes: account -> family -> genealogy person -> upload -> reload -> collaborator -> authorization isolation
- [ ] Failure paths validated: interrupted upload, duplicate, revoked collaborator, deleted media, expired session, malformed file, unsupported file
- [ ] `main` protected with required checks and review/merge policy
- [ ] Deployment health and rollback procedure validated
- [ ] Family plan bought, renewed and canceled with a test purchase in TestFlight, against the deployed backend
- [ ] App Store Server Notifications received from Apple by the deployed function
- [ ] Observability and release telemetry connected to real sources

## Release policy

Do not interpret this document, a merged PR, or a green local build as evidence that the Private Beta exit criteria have passed. Runtime validation must be captured from the actual CI, Firebase/GCP environment, provider configuration, and supported client devices.
