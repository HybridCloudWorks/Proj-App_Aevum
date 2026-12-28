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

run "space_comes_back_only_when_the_files_are_gone" {
  command = plan

  assert {
    condition = (
      google_cloudfunctions2_function.media_record_cleanup.event_trigger[0].event_type == "google.cloud.firestore.document.v1.deleted" &&
      google_cloudfunctions2_function.media_record_cleanup.event_trigger[0].trigger_region == "nam5" &&
      contains([for filter in google_cloudfunctions2_function.media_record_cleanup.event_trigger[0].event_filters : filter.value], "media_items/{mediaId}")
    )
    error_message = "Deleting a photo's record must delete its files."
  }
}

run "a_family_plan_is_recorded_by_the_server" {
  command = plan

  assert {
    condition = (
      google_cloudfunctions2_function.record_purchase.event_trigger[0].event_type == "google.cloud.firestore.document.v1.created" &&
      google_cloudfunctions2_function.record_purchase.event_trigger[0].trigger_region == "nam5" &&
      contains([for filter in google_cloudfunctions2_function.record_purchase.event_trigger[0].event_filters : filter.value], "purchase_claims/{claimId}")
    )
    error_message = "A purchase that the app hands in must be checked, in the database's own region."
  }

  assert {
    condition     = google_cloudfunctions2_function.record_purchase.service_config[0].environment_variables["APP_APPLE_ID"] == ""
    error_message = "Until the app has a store page, only test purchases may count."
  }
}

run "only_the_notification_address_is_public" {
  command = plan

  assert {
    condition = (
      google_cloud_run_service_iam_member.app_store_notification_public.member == "allUsers" &&
      google_cloud_run_service_iam_member.app_store_notification_public.service == "app-store-notification" &&
      google_cloud_run_service_iam_member.app_store_notification_public.role == "roles/run.invoker"
    )
    error_message = "Apple must be able to reach the notification function, and nobody needs more."
  }
}

run "the_apps_number_is_a_number" {
  command = plan

  variables {
    app_apple_id = "app.aevum"
  }

  expect_failures = [var.app_apple_id]
}
