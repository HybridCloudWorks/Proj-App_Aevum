# Plans the folder against a stand-in for Google, so no project is touched.
mock_provider "google" {}

variables {
  project_id              = "demo-aevum"
  firebase_storage_bucket = "demo-aevum.firebasestorage.app"
}

run "functions_follow_the_media_bucket" {
  command = plan

  assert {
    condition     = google_cloudfunctions2_function.preservation_processor.event_trigger[0].event_type == "google.cloud.storage.object.v1.finalized"
    error_message = "The preservation function must run when a photo arrives."
  }

  assert {
    condition     = google_cloudfunctions2_function.media_cleanup.event_trigger[0].event_type == "google.cloud.storage.object.v1.deleted"
    error_message = "The cleanup function must run when a photo is deleted."
  }

  assert {
    condition     = !contains(keys(google_project_service.apis), "aiplatform.googleapis.com")
    error_message = "Family photos must not go to a cloud AI service."
  }
}
