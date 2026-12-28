# Aevum infrastructure

Google Cloud resources for Aevum, in Terraform. Two folders, applied in this order:

1. **`data/terraform`**: the storage buckets. The functions need them to exist.
2. **`computeless/terraform`**: the functions, their service accounts and permissions.

Authentication, Firestore and the media bucket belong to the Firebase project and are not managed here.

| Function | Runs when | What it does |
| :-- | :-- | :-- |
| `preservation-processor` | an original photo arrives | Checks it, makes a display copy and a thumbnail, and copies the original to the archive bucket |
| `media-cleanup` | an original photo is deleted | Removes its copies and every archived version |
| `media-record-cleanup` | a photo's record is deleted | Removes every file of that photo, so its space is really free |
| `record-purchase` | the app hands in a purchase | Checks Apple's signature and records which family it pays for |
| `app-store-notification` | Apple reports a renewal, refund or end | Updates that record. The only function with a public address, and it acts only on what Apple signed |

The last two share the folder `src/functions/family-plans`. Its `AppleRootCA-G3.cer` is Apple's public root
certificate, and CI compares it with the copy that Apple ships in macOS.

Pull requests check both folders and never apply them. [Deploy the backend](../.github/workflows/deploy-backend.yml)
applies them after an approval. Set it up with [the release guide](../docs/release/releasing.md). The rules for
state and plans are in [Terraform state](../docs/infrastructure/terraform-state.md).
