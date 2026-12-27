"""Remove every copy of a photo once a family has deleted its original.

Clients may delete an original, but only trusted services may touch derivatives
and the archive. Without this function a deleted photo would live on in both.
"""

import os
from pathlib import PurePosixPath

import functions_framework
from google.api_core.exceptions import NotFound
from google.cloud import storage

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

    if not SOURCE_BUCKET or not ARCHIVE_BUCKET:
        raise RuntimeError("SOURCE_BUCKET and ARCHIVE_BUCKET must be configured")

    if bucket_name != SOURCE_BUCKET or not object_name:
        print("Ignoring event outside the media bucket")
        return

    prefix = media_prefix(object_name)
    if not prefix:
        print("Ignoring deletion of a non-original object")
        return

    copies = delete_all(SOURCE_BUCKET, prefix, versions=False)
    archived = delete_all(ARCHIVE_BUCKET, prefix, versions=True)
    print(f"Removed {copies} copies and {archived} archived versions under {prefix}")
