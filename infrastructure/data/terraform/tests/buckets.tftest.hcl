# Plans the folder against a stand-in for Google, so no project is touched.
mock_provider "google" {}

variables {
  project_id = "demo-aevum"
}

run "buckets_are_private" {
  command = plan

  assert {
    condition = alltrue([
      for bucket in [
        google_storage_bucket.uploads_temp,
        google_storage_bucket.archive,
        google_storage_bucket.gallery,
      ] : bucket.public_access_prevention == "enforced" && bucket.uniform_bucket_level_access
    ])
    error_message = "Every bucket must refuse public access."
  }

  assert {
    condition     = google_storage_bucket.archive.versioning[0].enabled
    error_message = "The archive must keep earlier versions."
  }
}
