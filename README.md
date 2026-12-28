# 🌳 Aevum - Global Family Heritage Platform

> **Vision**: Bridging generations by preserving and connecting global family heritage through AI-enhanced storytelling and geographic visualization.

![Aevum Banner](https://img.shields.io/badge/Aevum-Heritage-blue?style=for-the-badge&logo=firebase)
![Status](https://img.shields.io/badge/Status-In--Development-orange?style=for-the-badge)

---

## 🏛️ Project Architecture (Monorepo)

Aevum is organized as a unified monorepo containing both the web and native mobile platforms.

### 🧩 Core Modules

| Path              | Platform  | Tech Stack                       | Status                                          |
| :---------------- | :-------- | :------------------------------- | :---------------------------------------------- |
| `ios`             | Apple     | SwiftUI, iOS and visionOS 27     | First version, not released                     |
| `apps/web`        | Web       | React 18, Vite, Tailwind         | Private Beta features on, prototypes hidden     |
| `apps/mobile`     | Native    | Flutter 3.47.9 (pinned)          | Private Beta features on, prototypes hidden     |
| `infrastructure/` | Cloud     | Terraform, three Python functions| Checked in CI, applied by hand                  |
| `docs/`           | Shared    | Data contract, release, security | See the links below                             |

The iPhone, iPad and Vision Pro app in [`ios/`](ios/README.md) is where new work goes. The web and Flutter apps stay until it
replaces them.

Aevum is not released. What works today, what is a prototype and what is only planned is listed in the
[feature registry](docs/release/feature-registry.md). What is still missing before a beta is in the
[release checklist](docs/release/private-beta-checklist.md).

## 🚀 Quick Start

### 🌐 Web Project

Run installs from the repository root so local development and CI use the
single committed workspace lockfile:

```bash
npm ci
npm run dev --workspace=apps/web
```

The web app needs your Firebase project's settings. Copy `apps/web/.env.example` to
`apps/web/.env.local` and fill in the values from the Firebase console (Project settings, Your apps).
`.env.local` stays on your computer; never commit it. App Check keys are explained in
[docs/security/app-check.md](docs/security/app-check.md).

### 📱 Mobile Project

```bash
cd apps/mobile
flutter pub get
flutter run
```

Use the pinned Flutter version, or `pubspec.lock` will change and CI will refuse it. See
[Flutter version](docs/Flutter-Version-Management.md). Sign-in setup is in
[mobile sign-in](docs/auth/mobile-auth-setup.md).

### 🔐 Shared Infrastructure

To deploy Firestore or Storage rules:

```bash
firebase deploy --only firestore:rules
```

## 🧪 Tests and CI

```bash
npm run lint
npm test -- --run
npm run build
```

```bash
cd apps/mobile
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test
```

Every pull request runs [PR Validation](.github/workflows/validation.yml): web lint, tests, build and
coverage, the Firebase rules in an emulator, the preservation function, both Terraform folders, and the
Flutter analyzer, tests and Android debug build.

## 🚢 Deployment

The website is at [aevum-heritage.web.app](https://aevum-heritage.web.app). It is deployed by hand; there is
no deploy workflow yet ([#241](https://github.com/HybridCloudWorks/Proj-App_Aevum/issues/241)). The cloud
resources and their order are described in [infrastructure/README.md](infrastructure/README.md).

## 🗺️ Documentation & Mapping

We maintain a centralized documentation hub in the `docs/` folder:

- **[Strategic Docs](docs/)**: Migration logs, implementation plans, and walkthroughs.
- **[Design Baselines](docs/baselines/)**: 42 high-fidelity design captures for 1-to-1 UI matching.
- **[Canonical Data Contract](docs/data-contract.md)**: Versioned schema, ownership, mutation, and storage-path contract.

## 🔐 Security & Data (GDEF Guidelines)

- **RBAC**: Role-Based Access Control implemented via Firestore Security Rules.
- **Validation**: Strict input validation for all heritage data entry.
- **Privacy**: User-scoped data isolation for sensitive family memories.

## 🛠️ Tech Stack

- **Frontend**: React 18, Vite, JavaScript, TailwindCSS
- **State**: Zustand (Atomic state management)
- **Backend**: Firebase Auth, Firestore, Cloud Storage
- **Routing**: React Router 6 (Lazy-loaded routes)

---

## 📄 License

All rights reserved. See [LICENSE](LICENSE).
