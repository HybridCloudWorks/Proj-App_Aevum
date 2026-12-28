# Aevum infrastructure

Google Cloud resources for Aevum, in Terraform. Two folders, applied in this order:

1. **`data/terraform`**: the storage buckets. The functions need them to exist.
2. **`computeless/terraform`**: the functions, their service accounts and permissions.

Authentication, Firestore and the media bucket belong to the Firebase project and are not managed here.

| Function | Runs when | What it does |
| :-- | :-- | :-- |
| `preservation-processor` | an original photo arrives | Checks it, makes a display copy and a thumbnail, and copies the original to the archive bucket |
| `media-cleanup` | an original photo is deleted | Removes its copies and every archived version |

CI checks both folders and never applies them. How to keep state, review a plan and apply it is in
[Terraform state](../docs/infrastructure/terraform-state.md).
