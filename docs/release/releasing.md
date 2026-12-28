# Releasing Aevum

Two workflows, both started by hand from `main`. Each one waits for your approval before it changes
anything outside GitHub.

| Workflow | What it does after you approve |
| :-- | :-- |
| [Deploy the backend](../../.github/workflows/deploy-backend.yml) | Applies the Terraform, and deploys the security rules and indexes |
| [TestFlight](../../.github/workflows/testflight.yml) | Builds, signs and uploads the app |

Deploy the backend first. An app that meets older rules can't invite anybody.

## Set up once

None of this needs a Mac.

### 1. Google Cloud

The project needs Firebase's Blaze plan, because functions don't run on the free one. Blaze charges for use.

Open [Cloud Shell](https://shell.cloud.google.com) as an owner of the project and run:

```sh
git clone https://github.com/HybridCloudWorks/Proj-App_Aevum
Proj-App_Aevum/infrastructure/scripts/setup-deployment.sh aevum-heritage
```

It lets this repository deploy without a stored key, and ends with four values to copy. In GitHub, add them under
**Settings, Secrets and variables, Actions, Variables**. They are names, not secrets.

If the script lists buckets or functions that Terraform would create, import them before the first deployment.
For example, from `infrastructure/data/terraform` in Cloud Shell, after `terraform init` as described in
[Terraform state](../infrastructure/terraform-state.md):

```sh
terraform import -var=project_id=aevum-heritage google_storage_bucket.archive aevum-heritage-archive
```

### 2. Firebase console

1. **Authentication, Sign-in method:** turn on Apple. Under **OAuth code flow configuration**, give it
   your team ID and a Sign in with Apple key. Without the key, deleting an account can't take back Apple's
   permission. The services ID is only for websites and Android.
2. **App Check, Apps:** register the Aevum app with App Attest. Leave enforcement off for now. See
   [App Check](../security/app-check.md).

### 3. Apple developer account

1. **Identifiers:** register `app.aevum.aevumNative` with **Sign in with Apple** and **App Attest**.
2. **Profiles:** make an **App Store Connect** profile for that identifier, once for iOS and once for visionOS.
   Use the distribution certificate you already sign with.
3. **App Store Connect, Apps:** add a new app with that bundle ID. Choose iOS, and visionOS if you want it.

### 4. GitHub environments

Under **Settings, Environments**, make two: `production` and `testflight`. For each:

- **Required reviewers:** add yourself, and leave "Prevent self-review" off.
- **Deployment branches:** only `main`.

The workflows stop with an error when an environment has no reviewer, so nothing slips through without you.

Add these to the `testflight` environment:

| Name | Kind | What it is |
| :-- | :-- | :-- |
| `APPLE_TEAM_ID` | Variable | Your ten-character team ID |
| `ASC_API_KEY_ID` | Secret | The App Store Connect key's ID |
| `ASC_API_ISSUER_ID` | Secret | The issuer ID shown above the keys |
| `ASC_API_KEY_P8` | Secret | The key's `.p8` file in base64 |
| `DISTRIBUTION_CERT_P12` | Secret | The distribution certificate, `.p12` in base64 |
| `DISTRIBUTION_CERT_PASSWORD` | Secret | That file's password |
| `PROVISIONING_PROFILE_IOS` | Secret | The iOS profile in base64 |
| `PROVISIONING_PROFILE_VISIONOS` | Secret | The visionOS profile in base64, only for Vision Pro |

These are the names Hermes Mission Control uses. The key, the certificate and its password can be the same ones,
but GitHub never shows a stored secret, so take them from where you keep the originals. In PowerShell, this puts a
file on the clipboard in base64:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\path\to\file")) | Set-Clipboard
```

### 5. The family plan

Leave this until you want to sell. Until then the app shows nothing about a plan.

1. **App Store Connect, Business:** accept the Paid Apps agreement and add your bank and tax details. Join the
   Small Business Program, which lowers Apple's share from 30% to 15%.
2. **Your app, Subscriptions:** make one group, "Family plan", with two subscriptions at the same level:
   `app.aevum.family.yearly` (one year) and `app.aevum.family.monthly` (one month). Set your prices.
   - Leave **Family Sharing** off. One payment is for one archive, and the server refuses shared purchases.
   - Turn **Group Purchases** off. It sells a seat to each relative, and here relatives join free.
   - Turn on the **billing grace period**, so a failed card doesn't end a plan the same day.
3. **App Privacy:** give the address of your privacy policy, and add Purchase History to what the app collects.
   Apple requires the policy, and the store screen links to it.
4. In GitHub, add the repository variable `APP_APPLE_ID`: the number under **App Information, Apple ID**. Then deploy
   the backend. Without it the server accepts test purchases only.
5. In Cloud Shell, get the address that Apple calls:

   ```sh
   gcloud functions describe app-store-notification --region=us-central1 --format='value(url)'
   ```

   Put it under **App Information, App Store Server Notifications**, for production and for sandbox, version 2.

Purchases in TestFlight are free for the tester, and the server accepts them. Buy the plan there before you
submit the app: a submission needs both subscriptions attached to it.

If the deployment stops at `app_store_notification_public`, your Google organization forbids public addresses
(the policy "Domain restricted sharing"). Apple can't sign in to Google, so that one function needs an exception.

### What the plan unlocks

Space for photos: 1 GB for free, 25 GB with the plan. To change that, edit the numbers in `firestore.rules`
(`freeBytes`, `planBytes`) and in `ios/Aevum/Domain/FamilyPlan.swift` (`StorageAllowance`), then deploy the
backend and send a build. The app shows the numbers it was built with, so raise them on the server first and
lower them in the app first.

What a full archive costs you a month, estimated on Dec 27, 2026 from Google's prices, for photos of 4 MB and
eight relatives who each look at a fifth of them every month:

| Space | Photos | Google |
| --- | --- | --- |
| 1 GB | 250 | $0.08 |
| 25 GB | 6,250 | $1.90 |
| 50 GB | 12,500 | $3.80 |

Exporting costs you download fees: about $0.12 per GB, so $3 each time somebody exports a full 25 GB.

As a yardstick, $39.99 a year leaves about $2.83 a month after Apple's 15%.

## Deploy the backend

1. **Actions, Deploy the backend, Run workflow.**
2. Open the run and read its summary: the Terraform plan, and how the live rules differ.
3. Press **Review deployments** and approve. Buckets come first, so a first run asks again for the functions.

If the plan deletes or replaces something, the summary says so at the top. Reject it unless you expected that.

## Send a build to TestFlight

1. Raise `MARKETING_VERSION` in `ios/project.yml` when the version changes. The build number takes care of itself.
2. **Actions, TestFlight, Run workflow**, and choose iOS, visionOS or both.
3. Approve.

A Vision Pro build can take hours the first time, because Google ships Firestore for visionOS as source only.
Later builds reuse what is compiled.

App Store Connect then processes the build. Testers in your own team can install it without a review. Anybody
else needs Apple's beta review first.
