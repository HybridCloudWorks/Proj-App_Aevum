terraform {
  required_version = ">= 1.6.0, < 2.0.0"

  # Partial backend configuration. Supply bucket/prefix per environment during
  # terraform init; CI uses -backend=false for static validation.
  backend "gcs" {}

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "2.8.1"
    }
  }
}

variable "project_id" {
  description = "GCP/Firebase project ID"
  type        = string
}

variable "region" {
  description = "GCP region. The Firebase Storage bucket used for Eventarc must be compatible with this trigger region."
  type        = string
  default     = "us-central1"
}

variable "firebase_storage_bucket" {
  description = "Firebase Storage bucket written by Aevum clients."
  type        = string
}

variable "firestore_location" {
  description = "Where the Firestore database is. Its events can only be received there."
  type        = string
  default     = "nam5"
}

variable "app_apple_id" {
  description = "The app's number in App Store Connect. While it is empty, only test purchases count."
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^[0-9]*$", var.app_apple_id))
    error_message = "The app's Apple ID has digits only, or is empty."
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# Existing buckets created by infrastructure/data/terraform.
# uploads_temp is build-source staging only; it is not client-facing.
data "google_storage_bucket" "uploads_temp" {
  name = "${var.project_id}-uploads-temp"
}

data "google_storage_bucket" "archive" {
  name = "${var.project_id}-archive"
}

# Firebase Storage is the canonical client upload front door and derivative store.
data "google_storage_bucket" "firebase_media" {
  name = var.firebase_storage_bucket
}

data "google_storage_project_service_account" "gcs" {
  project = var.project_id
}

resource "google_project_service" "apis" {
  for_each = toset([
    "run.googleapis.com",
    "cloudfunctions.googleapis.com",
    "cloudbuild.googleapis.com",
    "eventarc.googleapis.com",
    "artifactregistry.googleapis.com",
    "pubsub.googleapis.com"
  ])

  service            = each.key
  disable_on_destroy = false
}

resource "google_service_account" "preservation_sa" {
  account_id   = "aevum-preservation-sa"
  display_name = "Aevum preservation processor"
}

resource "google_service_account" "plans_sa" {
  account_id   = "aevum-family-plans-sa"
  display_name = "Aevum family plans"
}

resource "google_service_account" "cleanup_sa" {
  account_id   = "aevum-media-cleanup-sa"
  display_name = "Aevum media cleanup"
}

# Direct Cloud Storage Eventarc events require the Google-managed GCS service
# account to publish into Pub/Sub.
resource "google_project_iam_member" "gcs_pubsub_publisher" {
  project = var.project_id
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${data.google_storage_project_service_account.gcs.email_address}"
}

# The function identities receive only the delivery/runtime permissions common
# to their own Eventarc-triggered Cloud Run services.
resource "google_project_iam_member" "preservation_run_invoker" {
  project = var.project_id
  role    = "roles/run.invoker"
  member  = "serviceAccount:${google_service_account.preservation_sa.email}"
}

resource "google_project_iam_member" "preservation_event_receiver" {
  project = var.project_id
  role    = "roles/eventarc.eventReceiver"
  member  = "serviceAccount:${google_service_account.preservation_sa.email}"
}

# Preservation reads originals, writes immutable derivatives, and writes archive
# copies.
resource "google_storage_bucket_iam_member" "preservation_media_viewer" {
  bucket = data.google_storage_bucket.firebase_media.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.preservation_sa.email}"
}

resource "google_storage_bucket_iam_member" "preservation_media_creator" {
  bucket = data.google_storage_bucket.firebase_media.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.preservation_sa.email}"
}

resource "google_storage_bucket_iam_member" "preservation_archive_creator" {
  bucket = data.google_storage_bucket.archive.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.preservation_sa.email}"
}

resource "google_project_iam_member" "preservation_firestore_user" {
  project = var.project_id
  role    = "roles/datastore.user"
  member  = "serviceAccount:${google_service_account.preservation_sa.email}"
}

# Cleanup lists and deletes the copies of a deleted photo in the media and
# archive buckets. It has no Firestore permission.
resource "google_project_iam_member" "cleanup_run_invoker" {
  project = var.project_id
  role    = "roles/run.invoker"
  member  = "serviceAccount:${google_service_account.cleanup_sa.email}"
}

resource "google_project_iam_member" "cleanup_event_receiver" {
  project = var.project_id
  role    = "roles/eventarc.eventReceiver"
  member  = "serviceAccount:${google_service_account.cleanup_sa.email}"
}

resource "google_storage_bucket_iam_member" "cleanup_media_user" {
  bucket = data.google_storage_bucket.firebase_media.name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.cleanup_sa.email}"
}

resource "google_storage_bucket_iam_member" "cleanup_archive_user" {
  bucket = data.google_storage_bucket.archive.name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.cleanup_sa.email}"
}

# Family plans read families and write what they have paid for. This identity has
# no access to a photo.
resource "google_project_iam_member" "plans_run_invoker" {
  project = var.project_id
  role    = "roles/run.invoker"
  member  = "serviceAccount:${google_service_account.plans_sa.email}"
}

resource "google_project_iam_member" "plans_event_receiver" {
  project = var.project_id
  role    = "roles/eventarc.eventReceiver"
  member  = "serviceAccount:${google_service_account.plans_sa.email}"
}

resource "google_project_iam_member" "plans_firestore_user" {
  project = var.project_id
  role    = "roles/datastore.user"
  member  = "serviceAccount:${google_service_account.plans_sa.email}"
}

# -----------------------------------------------------------------------------
# Preservation processor source package
# -----------------------------------------------------------------------------

data "archive_file" "source" {
  type        = "zip"
  source_dir  = "${path.module}/../../src/functions/preservation-processor"
  output_path = "${path.module}/function-source.zip"
}

resource "google_storage_bucket_object" "source_zip" {
  name   = "function-build-sources/preservation-${data.archive_file.source.output_sha}.zip"
  bucket = data.google_storage_bucket.uploads_temp.name
  source = data.archive_file.source.output_path
}

resource "google_cloudfunctions2_function" "preservation_processor" {
  depends_on = [
    google_project_iam_member.gcs_pubsub_publisher,
    google_project_iam_member.preservation_run_invoker,
    google_project_iam_member.preservation_event_receiver,
    google_storage_bucket_iam_member.preservation_media_viewer,
    google_storage_bucket_iam_member.preservation_media_creator,
    google_storage_bucket_iam_member.preservation_archive_creator,
    google_project_iam_member.preservation_firestore_user,
  ]

  name        = "preservation-processor"
  location    = var.region
  description = "Preserves canonical Firebase media originals, creates immutable WebP derivatives, and archives the exact source generation."

  build_config {
    runtime     = "python311"
    entry_point = "process_upload"
    source {
      storage_source {
        bucket = data.google_storage_bucket.uploads_temp.name
        object = google_storage_bucket_object.source_zip.name
      }
    }
  }

  service_config {
    max_instance_count    = 10
    available_memory      = "512M"
    timeout_seconds       = 120
    service_account_email = google_service_account.preservation_sa.email
    environment_variables = {
      SOURCE_BUCKET  = data.google_storage_bucket.firebase_media.name
      ARCHIVE_BUCKET = data.google_storage_bucket.archive.name
    }
  }

  event_trigger {
    trigger_region        = var.region
    event_type            = "google.cloud.storage.object.v1.finalized"
    retry_policy          = "RETRY_POLICY_RETRY"
    service_account_email = google_service_account.preservation_sa.email

    event_filters {
      attribute = "bucket"
      value     = data.google_storage_bucket.firebase_media.name
    }
  }
}

# -----------------------------------------------------------------------------
# Media cleanup source package
# -----------------------------------------------------------------------------

data "archive_file" "cleanup_source" {
  type        = "zip"
  source_dir  = "${path.module}/../../src/functions/media-cleanup"
  output_path = "${path.module}/media-cleanup-source.zip"
}

resource "google_storage_bucket_object" "cleanup_source_zip" {
  name   = "function-build-sources/media-cleanup-${data.archive_file.cleanup_source.output_sha}.zip"
  bucket = data.google_storage_bucket.uploads_temp.name
  source = data.archive_file.cleanup_source.output_path
}

resource "google_cloudfunctions2_function" "media_cleanup" {
  depends_on = [
    google_project_iam_member.gcs_pubsub_publisher,
    google_project_iam_member.cleanup_run_invoker,
    google_project_iam_member.cleanup_event_receiver,
    google_storage_bucket_iam_member.cleanup_media_user,
    google_storage_bucket_iam_member.cleanup_archive_user,
  ]

  name        = "media-cleanup"
  location    = var.region
  description = "Removes the derivatives and archived versions of a photo after its original is deleted."

  build_config {
    runtime     = "python311"
    entry_point = "clean_up_media"
    source {
      storage_source {
        bucket = data.google_storage_bucket.uploads_temp.name
        object = google_storage_bucket_object.cleanup_source_zip.name
      }
    }
  }

  service_config {
    max_instance_count    = 5
    available_memory      = "256M"
    timeout_seconds       = 120
    service_account_email = google_service_account.cleanup_sa.email
    environment_variables = {
      SOURCE_BUCKET  = data.google_storage_bucket.firebase_media.name
      ARCHIVE_BUCKET = data.google_storage_bucket.archive.name
    }
  }

  event_trigger {
    trigger_region        = var.region
    event_type            = "google.cloud.storage.object.v1.deleted"
    retry_policy          = "RETRY_POLICY_RETRY"
    service_account_email = google_service_account.cleanup_sa.email

    event_filters {
      attribute = "bucket"
      value     = data.google_storage_bucket.firebase_media.name
    }
  }
}

# A photo's record is what counts against a family's space. When it goes, the files
# go too, so nobody can keep a photo and get its space back.
resource "google_cloudfunctions2_function" "media_record_cleanup" {
  depends_on = [
    google_project_iam_member.cleanup_run_invoker,
    google_project_iam_member.cleanup_event_receiver,
    google_storage_bucket_iam_member.cleanup_media_user,
    google_storage_bucket_iam_member.cleanup_archive_user,
  ]

  name        = "media-record-cleanup"
  location    = var.region
  description = "Removes every file of a photo after its record is deleted."

  build_config {
    runtime     = "python311"
    entry_point = "clean_up_record"
    source {
      storage_source {
        bucket = data.google_storage_bucket.uploads_temp.name
        object = google_storage_bucket_object.cleanup_source_zip.name
      }
    }
  }

  service_config {
    max_instance_count    = 5
    available_memory      = "256M"
    timeout_seconds       = 120
    service_account_email = google_service_account.cleanup_sa.email
    environment_variables = {
      SOURCE_BUCKET  = data.google_storage_bucket.firebase_media.name
      ARCHIVE_BUCKET = data.google_storage_bucket.archive.name
    }
  }

  event_trigger {
    trigger_region        = var.firestore_location
    event_type            = "google.cloud.firestore.document.v1.deleted"
    retry_policy          = "RETRY_POLICY_RETRY"
    service_account_email = google_service_account.cleanup_sa.email

    event_filters {
      attribute = "database"
      value     = "(default)"
    }

    event_filters {
      attribute = "document"
      value     = "media_items/{mediaId}"
      operator  = "match-path-pattern"
    }
  }
}

# -----------------------------------------------------------------------------
# Family plans: one source package, two functions
# -----------------------------------------------------------------------------

data "archive_file" "plans_source" {
  type        = "zip"
  source_dir  = "${path.module}/../../src/functions/family-plans"
  output_path = "${path.module}/family-plans-source.zip"
}

resource "google_storage_bucket_object" "plans_source_zip" {
  name   = "function-build-sources/family-plans-${data.archive_file.plans_source.output_sha}.zip"
  bucket = data.google_storage_bucket.uploads_temp.name
  source = data.archive_file.plans_source.output_path
}

resource "google_cloudfunctions2_function" "record_purchase" {
  depends_on = [
    google_project_iam_member.plans_run_invoker,
    google_project_iam_member.plans_event_receiver,
    google_project_iam_member.plans_firestore_user,
  ]

  name        = "record-purchase"
  location    = var.region
  description = "Checks a purchase that the app hands in, and records which family it pays for."

  build_config {
    runtime     = "python311"
    entry_point = "record_purchase"
    source {
      storage_source {
        bucket = data.google_storage_bucket.uploads_temp.name
        object = google_storage_bucket_object.plans_source_zip.name
      }
    }
  }

  service_config {
    max_instance_count    = 5
    available_memory      = "256M"
    timeout_seconds       = 60
    service_account_email = google_service_account.plans_sa.email
    environment_variables = {
      APP_APPLE_ID = var.app_apple_id
    }
  }

  event_trigger {
    trigger_region        = var.firestore_location
    event_type            = "google.cloud.firestore.document.v1.created"
    retry_policy          = "RETRY_POLICY_RETRY"
    service_account_email = google_service_account.plans_sa.email

    event_filters {
      attribute = "database"
      value     = "(default)"
    }

    event_filters {
      attribute = "document"
      value     = "purchase_claims/{claimId}"
      operator  = "match-path-pattern"
    }
  }
}

resource "google_cloudfunctions2_function" "app_store_notification" {
  depends_on = [google_project_iam_member.plans_firestore_user]

  name        = "app-store-notification"
  location    = var.region
  description = "Hears from Apple when a family's subscription renews, ends or is refunded."

  build_config {
    runtime     = "python311"
    entry_point = "app_store_notification"
    source {
      storage_source {
        bucket = data.google_storage_bucket.uploads_temp.name
        object = google_storage_bucket_object.plans_source_zip.name
      }
    }
  }

  service_config {
    max_instance_count    = 5
    available_memory      = "256M"
    timeout_seconds       = 60
    ingress_settings      = "ALLOW_ALL"
    service_account_email = google_service_account.plans_sa.email
    environment_variables = {
      APP_APPLE_ID = var.app_apple_id
    }
  }
}

# Apple can't sign in to Google, so this one address is open to everybody. The
# function acts only on messages that carry Apple's signature.
resource "google_cloud_run_service_iam_member" "app_store_notification_public" {
  project  = var.project_id
  location = var.region
  service  = google_cloudfunctions2_function.app_store_notification.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

output "app_store_notification_url" {
  description = "Goes into App Store Connect, for production and sandbox notifications."
  value       = google_cloudfunctions2_function.app_store_notification.url
}
