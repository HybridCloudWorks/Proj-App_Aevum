"""Remove every copy of a photo once a family has deleted it.

Clients may delete an original, but only trusted services may touch derivatives
and the archive. Without these functions a deleted photo would live on in both.

- clean_up_media runs when the original is deleted.
- clean_up_record runs when the photo's record is deleted, which is what gives the
  family its space back. So the files must go too, whoever deleted the record and
  whatever the app did or didn't do before.
"""

import os
from pathlib import PurePosixPath

import functions_framework
from google.api_core.exceptions import NotFound
from google.cloud import storage
from google.events.cloud import firestore as firestore_events

SOURCE_BUCKET = os.environ.get("SOURCE_BUCKET")
ARCHIVE_BUCKET = os.environ.get("ARCHIVE_BUCKET")

storage_client = None


def get_storage_client():
    """Create the Storage client lazily so ignored events need no credentials."""
    global storage_client
    if storage_client is None:
        storage_client = storage.Client()
    return storage_client


def media_prefix(object_name):
    """Return the prefix holding every copy of one photo, or None.

    Only canonical original paths qualify. Deleting a derivative, a member photo
    or anything else must never remove a whole folder.
    """
    parts = PurePosixPath(object_name).parts
    if len(parts) != 6:
        return None
    if parts[0] != "families" or parts[2] != "media" or parts[4] != "original":
        return None
    if any(part in {".", ".."} for part in parts):
        return None
    # The trailing slash keeps media "abc" from matching media "abcd".
    return f"families/{parts[1]}/media/{parts[3]}/"


def record_prefix(event):
    """Return the prefix for the photo whose record was deleted, or None."""
    parts = event.old_value.name.partition("/documents/")[2].split("/")
    if len(parts) != 2 or parts[0] != "media_items":
        return None
    if "familyId" not in event.old_value.fields:
        return None
    family_id = event.old_value.fields["familyId"].string_value
    if not family_id or "/" in family_id:
        return None
    return media_prefix(f"families/{family_id}/media/{parts[1]}/original/any")


def require_buckets():
    if not SOURCE_BUCKET or not ARCHIVE_BUCKET:
        raise RuntimeError("SOURCE_BUCKET and ARCHIVE_BUCKET must be configured")


def remove_every_copy(prefix):
    copies = delete_all(SOURCE_BUCKET, prefix, versions=False)
    archived = delete_all(ARCHIVE_BUCKET, prefix, versions=True)
    print(f"Removed {copies} copies and {archived} archived versions under {prefix}")


def delete_all(bucket_name, prefix, versions):
    """Delete every object, and every old version where asked, under a prefix."""
    deleted = 0
    blobs = get_storage_client().list_blobs(
        bucket_name, prefix=prefix, versions=versions
    )
    for blob in blobs:
        try:
            blob.delete()
            deleted += 1
        except NotFound:
            # A retry or a parallel delivery got there first.
            continue
    return deleted


@functions_framework.cloud_event
def clean_up_media(cloud_event):
    """Handle google.cloud.storage.object.v1.deleted for one original."""
    data = cloud_event.data
    bucket_name = data.get("bucket")
    object_name = data.get("name")

    require_buckets()
    if bucket_name != SOURCE_BUCKET or not object_name:
        print("Ignoring event outside the media bucket")
        return

    prefix = media_prefix(object_name)
    if not prefix:
        print("Ignoring deletion of a non-original object")
        return

    remove_every_copy(prefix)


@functions_framework.cloud_event
def clean_up_record(cloud_event):
    """Handle google.cloud.firestore.document.v1.deleted for one photo's record."""
    require_buckets()
    event = firestore_events.DocumentEventData.deserialize(cloud_event.data)
    prefix = record_prefix(event)
    if not prefix:
        print("Ignoring the deletion of something other than a photo")
        return

    remove_every_copy(prefix)
