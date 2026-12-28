import importlib.util
from pathlib import Path
import unittest
from unittest.mock import Mock, call

from google.api_core.exceptions import NotFound
from google.events.cloud.firestore import DocumentEventData

MODULE_PATH = Path(__file__).resolve().parents[1] / "main.py"
spec = importlib.util.spec_from_file_location("media_cleanup", MODULE_PATH)
cleanup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cleanup)

ORIGINAL = "families/family-a/media/media-a/original/photo.heic"
PREFIX = "families/family-a/media/media-a/"


class CloudEvent(dict):
    def __init__(self, name, bucket="demo-media"):
        super().__init__(id="event-1")
        self.data = {"bucket": bucket, "name": name}


class RecordDeleted(dict):
    """What Firestore sends, in the form it sends it."""

    def __init__(self, path="media_items/media-a", family_id="family-a"):
        super().__init__(id="event-2")
        fields = {} if family_id is None else {"familyId": {"string_value": family_id}}
        name = f"projects/demo/databases/(default)/documents/{path}"
        self.data = DocumentEventData.serialize(
            DocumentEventData({"old_value": {"name": name, "fields": fields}})
        )


class MediaCleanupTest(unittest.TestCase):
    def setUp(self):
        cleanup.SOURCE_BUCKET = "demo-media"
        cleanup.ARCHIVE_BUCKET = "demo-archive"
        self.client = Mock()
        self.client.list_blobs.return_value = []
        cleanup.storage_client = self.client

    def test_only_originals_name_a_folder_to_clean(self):
        self.assertEqual(cleanup.media_prefix(ORIGINAL), PREFIX)
        for name in [
            "families/family-a/media/media-a/derived/42/display.webp",
            "families/family-a/members/person-a/photo.jpg",
            "families/family-a/media/media-a/original",
            "families/family-a/media/../original/photo.jpg",
            "users/user-a/profile/avatar.jpg",
            "",
        ]:
            self.assertIsNone(cleanup.media_prefix(name), name)

    def test_removes_derivatives_and_every_archived_version(self):
        copies = [Mock(), Mock()]
        versions = [Mock(), Mock(), Mock()]
        self.client.list_blobs.side_effect = [copies, versions]

        cleanup.clean_up_media(CloudEvent(ORIGINAL))

        self.assertEqual(
            self.client.list_blobs.call_args_list,
            [
                call("demo-media", prefix=PREFIX, versions=False),
                call("demo-archive", prefix=PREFIX, versions=True),
            ],
        )
        for blob in copies + versions:
            blob.delete.assert_called_once_with()

    def test_a_retry_after_a_partial_run_succeeds(self):
        gone, left = Mock(), Mock()
        gone.delete.side_effect = NotFound("already deleted")
        self.client.list_blobs.side_effect = [[gone, left], []]

        cleanup.clean_up_media(CloudEvent(ORIGINAL))

        left.delete.assert_called_once_with()

    def test_other_objects_and_buckets_are_left_alone(self):
        cleanup.clean_up_media(CloudEvent("users/user-a/profile/avatar.jpg"))
        cleanup.clean_up_media(CloudEvent(PREFIX + "derived/42/display.webp"))
        cleanup.clean_up_media(CloudEvent(ORIGINAL, bucket="demo-archive"))
        self.client.list_blobs.assert_not_called()

    def test_deleting_the_record_removes_the_files_too(self):
        original, version = Mock(), Mock()
        self.client.list_blobs.side_effect = [[original], [version]]

        cleanup.clean_up_record(RecordDeleted())

        self.assertEqual(
            self.client.list_blobs.call_args_list,
            [
                call("demo-media", prefix=PREFIX, versions=False),
                call("demo-archive", prefix=PREFIX, versions=True),
            ],
        )
        original.delete.assert_called_once_with()
        version.delete.assert_called_once_with()

    def test_a_record_that_names_no_photo_removes_nothing(self):
        for event in [
            RecordDeleted(path="family_members/media-a"),
            RecordDeleted(path="media_items/media-a/notes/one"),
            RecordDeleted(family_id=None),
            RecordDeleted(family_id=""),
            RecordDeleted(family_id="family-a/media"),
            RecordDeleted(family_id=".."),
        ]:
            cleanup.clean_up_record(event)
        self.client.list_blobs.assert_not_called()

    def test_missing_configuration_fails_loudly(self):
        cleanup.ARCHIVE_BUCKET = None
        with self.assertRaises(RuntimeError):
            cleanup.clean_up_media(CloudEvent(ORIGINAL))
        with self.assertRaises(RuntimeError):
            cleanup.clean_up_record(RecordDeleted())
        self.client.list_blobs.assert_not_called()


if __name__ == "__main__":
    unittest.main()
