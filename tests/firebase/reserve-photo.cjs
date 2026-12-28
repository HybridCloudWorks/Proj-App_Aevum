const { doc, increment, serverTimestamp, writeBatch } = require("firebase/firestore");

/** Reserves a photo and counts it, in one batch, the way the app does. */
function reservePhoto(db, mediaId, record) {
  const batch = writeBatch(db);
  batch.set(doc(db, "media_items", mediaId), record);
  batch.set(
    doc(db, "family_usage", record.familyId),
    { bytes: increment(record.bytes), mediaId, updatedAt: serverTimestamp() },
    { merge: true },
  );
  return batch.commit();
}

module.exports = { reservePhoto };
