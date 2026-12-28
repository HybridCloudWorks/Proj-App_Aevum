// Contract coverage target: docs/data-contract.md (v4.0.0)
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");
const {
  collection: collectionOf,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  setDoc,
  updateDoc,
  where,
  writeBatch,
} = require("firebase/firestore");
const { deleteObject, getBytes, ref, uploadBytes } = require("firebase/storage");
const { reservePhoto } = require("./reserve-photo.cjs");

const projectId = process.env.GCLOUD_PROJECT || "demo-aevum";
let testEnv;
let failures = 0;

const familyId = "family-a";
const ownerId = "owner";
const editorId = "editor";
const viewerId = "viewer";
const outsiderId = "outsider";

async function run(name, test) {
  try {
    await test();
    console.log(`PASS ${name}`);
  } catch (error) {
    failures += 1;
    console.error(`FAIL ${name}`);
    console.error(error);
  }
}

async function seed() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();

    await setDoc(doc(db, "families", familyId), {
      name: "Test Family",
      description: "Rules test fixture",
      ownerId,
      createdBy: ownerId,
      collaboratorIds: [ownerId, editorId, viewerId],
      memberCount: 0,
      createdAt: "fixture-created",
      updatedAt: "fixture-updated",
    });

    await setDoc(
      doc(db, "families", familyId, "collaborators", editorId),
      {
        userId: editorId,
        role: "editor",
        status: "active",
        invitedBy: ownerId,
        createdAt: "fixture-created",
        updatedAt: "fixture-updated",
      },
    );

    await setDoc(
      doc(db, "families", familyId, "collaborators", viewerId),
      {
        userId: viewerId,
        role: "viewer",
        status: "active",
        invitedBy: ownerId,
        createdAt: "fixture-created",
        updatedAt: "fixture-updated",
      },
    );

    await setDoc(doc(db, "users", ownerId), {
      uid: ownerId,
      displayName: "Owner",
      createdAt: "fixture-created",
      updatedAt: "fixture-updated",
    });

    await setDoc(doc(db, "media_items", "seeded-media"), {
      hidden: false,
      familyId,
      createdBy: ownerId,
      uploadedBy: ownerId,
      title: "Seeded",
      description: "",
      tags: [],
      memberIds: [],
      status: "processed",
      aiStatus: "completed",
      storage: { displayGsUri: "gs://test/display.webp" },
      createdAt: "fixture-created",
      updatedAt: "fixture-updated",
    });

    await setDoc(doc(db, "media_items", "storage-media"), {
      hidden: false,
      familyId,
      createdBy: ownerId,
      uploadedBy: ownerId,
      title: "Storage fixture",
      fileName: "photo.jpg",
      bytes: 3,
      description: "",
      tags: [],
      memberIds: [],
      status: "uploading",
      aiStatus: "waiting",
      storage: {},
      createdAt: "fixture-created",
      updatedAt: "fixture-updated",
    });
  });
}

async function main() {
  testEnv = await initializeTestEnvironment({
    projectId,
    firestore: { rules: fs.readFileSync("firestore.rules", "utf8") },
    storage: { rules: fs.readFileSync("storage.rules", "utf8") },
  });

  await seed();

  const owner = testEnv.authenticatedContext(ownerId);
  const editor = testEnv.authenticatedContext(editorId);
  const viewer = testEnv.authenticatedContext(viewerId);
  const outsider = testEnv.authenticatedContext(outsiderId);
  const admin = testEnv.authenticatedContext("platform-admin", { admin: true });
  const anonymous = testEnv.unauthenticatedContext();

  await run("anonymous cannot read a family", async () => {
    await assertFails(getDoc(doc(anonymous.firestore(), "families", familyId)));
  });

  await run("owner/editor/viewer can read their family", async () => {
    await assertSucceeds(getDoc(doc(owner.firestore(), "families", familyId)));
    await assertSucceeds(getDoc(doc(editor.firestore(), "families", familyId)));
    await assertSucceeds(getDoc(doc(viewer.firestore(), "families", familyId)));
  });

  await run("outsider cannot read family but platform admin can", async () => {
    await assertFails(getDoc(doc(outsider.firestore(), "families", familyId)));
    await assertSucceeds(getDoc(doc(admin.firestore(), "families", familyId)));
  });

  await run("viewer cannot create genealogy data but editor can", async () => {
    const viewerPerson = doc(viewer.firestore(), "family_members", "viewer-person");
    await assertFails(
      setDoc(viewerPerson, {
        hidden: false,
        familyId,
        createdBy: viewerId,
        name: "Denied",
        role: "Relative",
        parentIds: [],
        spouseIds: [],
        childIds: [],
        createdAt: "viewer-created",
        updatedAt: "viewer-created",
      }),
    );

    const editorPerson = doc(editor.firestore(), "family_members", "editor-person");
    await assertSucceeds(
      setDoc(editorPerson, {
        hidden: false,
        familyId,
        createdBy: editorId,
        name: "Allowed",
        role: "Relative",
        parentIds: [],
        spouseIds: [],
        childIds: [],
        createdAt: "editor-created",
        updatedAt: "editor-created",
      }),
    );
  });

  await run("client cannot self-elevate profile to admin", async () => {
    await assertFails(
      updateDoc(doc(owner.firestore(), "users", ownerId), {
        admin: true,
        updatedAt: "attempted-escalation",
      }),
    );
  });

  await run("new profile cannot create client-controlled privileges", async () => {
    const newUserId = "new-profile-user";
    const newUser = testEnv.authenticatedContext(newUserId);

    await assertFails(
      setDoc(doc(newUser.firestore(), "users", newUserId), {
        uid: newUserId,
        email: "new@example.test",
        displayName: "New User",
        admin: true,
        createdAt: "profile-created",
        updatedAt: "profile-created",
      }),
    );

    await assertSucceeds(
      setDoc(doc(newUser.firestore(), "users", newUserId), {
        uid: newUserId,
        email: "new@example.test",
        displayName: "New User",
        createdAt: "profile-created",
        updatedAt: "profile-created",
      }),
    );
  });

  await run("owner can create only an uploading media reservation", async () => {
    await assertSucceeds(
      reservePhoto(owner.firestore(), "reservation-ok", {
        hidden: false,
        familyId,
        createdBy: ownerId,
        uploadedBy: ownerId,
        title: "Upload",
        fileName: "photo.jpg",
        bytes: 3,
        description: "",
        tags: [],
        memberIds: [],
        status: "uploading",
        aiStatus: "waiting",
        storage: {},
        createdAt: "reservation-created",
        updatedAt: "reservation-created",
      }),
    );

    await assertFails(
      reservePhoto(owner.firestore(), "reservation-spoof", {
        hidden: false,
        familyId,
        createdBy: ownerId,
        uploadedBy: ownerId,
        title: "Spoof",
        fileName: "photo.jpg",
        bytes: 3,
        description: "",
        tags: [],
        memberIds: [],
        status: "processed",
        aiStatus: "completed",
        storage: { displayGsUri: "gs://spoof" },
        createdAt: "reservation-created",
        updatedAt: "reservation-created",
      }),
    );
  });

  await run("editor cannot spoof backend-owned media processing fields", async () => {
    await assertFails(
      updateDoc(doc(editor.firestore(), "media_items", "seeded-media"), {
        processing: { eventId: "spoof" },
        updatedAt: "spoof-attempt",
      }),
    );
  });

  await run("owner can finalize a reserved upload through the allowed transition", async () => {
    await assertSucceeds(
      updateDoc(doc(owner.firestore(), "media_items", "reservation-ok"), {
        status: "uploaded",
        photoUrl: "https://example.test/original",
        thumbnailUrl: null,
        storage: {
          originalPath:
            "families/family-a/media/reservation-ok/original/photo.jpg",
        },
        imageMetadata: { width: 100, height: 100 },
        uploadCompletedAt: "upload-finished",
        updatedAt: "upload-finished",
      }),
    );
  });

  await run("active collaborator creation must be atomic with family membership", async () => {
    const nonAtomicRef = doc(
      owner.firestore(),
      "families",
      familyId,
      "collaborators",
      "non-atomic-viewer",
    );
    await assertFails(
      setDoc(nonAtomicRef, {
        userId: "non-atomic-viewer",
        role: "viewer",
        status: "active",
        invitedBy: ownerId,
        createdAt: "membership-created",
        updatedAt: "membership-created",
      }),
    );

    const db = owner.firestore();
    const batch = writeBatch(db);
    batch.update(doc(db, "families", familyId), {
      collaboratorIds: [ownerId, editorId, viewerId, "atomic-viewer"],
      updatedAt: "membership-updated",
    });
    batch.set(
      doc(db, "families", familyId, "collaborators", "atomic-viewer"),
      {
        userId: "atomic-viewer",
        role: "viewer",
        status: "active",
        invitedBy: ownerId,
        createdAt: "membership-created",
        updatedAt: "membership-created",
      },
    );
    await assertSucceeds(batch.commit());
  });

  await run("cross-family records are unreadable and unwritable", async () => {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "families", "family-b"), {
        name: "Other Family",
        ownerId: outsiderId,
        createdBy: outsiderId,
        collaboratorIds: [outsiderId],
        createdAt: "fixture-created",
        updatedAt: "fixture-updated",
      });
      await setDoc(doc(context.firestore(), "family_members", "family-b-person"), {
        hidden: false,
        familyId: "family-b",
        createdBy: outsiderId,
        name: "Other Person",
        createdAt: "fixture-created",
        updatedAt: "fixture-updated",
      });
    });

    await assertFails(
      getDoc(doc(owner.firestore(), "family_members", "family-b-person")),
    );
    await assertFails(
      setDoc(doc(owner.firestore(), "family_members", "family-b-write"), {
        hidden: false,
        familyId: "family-b",
        createdBy: ownerId,
        name: "Cross-family write",
        createdAt: "attempted",
        updatedAt: "attempted",
      }),
    );
  });

  await run("family ownership and creation identity are immutable", async () => {
    await assertFails(
      updateDoc(doc(owner.firestore(), "families", familyId), {
        ownerId: editorId,
        updatedAt: "attempted-transfer",
      }),
    );
    await assertFails(
      updateDoc(doc(owner.firestore(), "families", familyId), {
        createdBy: editorId,
        updatedAt: "attempted-reassignment",
      }),
    );
  });

  await run("genealogical identity fields cannot be reassigned", async () => {
    await assertFails(
      updateDoc(doc(editor.firestore(), "family_members", "editor-person"), {
        hidden: false,
        familyId: "family-b",
        updatedAt: "attempted-family-change",
      }),
    );
    await assertFails(
      updateDoc(doc(editor.firestore(), "family_members", "editor-person"), {
        createdBy: ownerId,
        updatedAt: "attempted-creator-change",
      }),
    );
    await assertFails(
      updateDoc(doc(editor.firestore(), "family_members", "editor-person"), {
        createdAt: "attempted-created-at-change",
        updatedAt: "attempted-created-at-change",
      }),
    );
  });

  await run("an editor can say where a photo was taken, and a viewer can't", async () => {
    const place = { name: "Whitby", latitude: 54.486, longitude: -0.613 };
    await assertSucceeds(
      updateDoc(doc(editor.firestore(), "media_items", "seeded-media"), { place, updatedAt: "place" }),
    );
    await assertFails(
      updateDoc(doc(viewer.firestore(), "media_items", "seeded-media"), { place: null, updatedAt: "no" }),
    );
  });

  await run("media ownership fields cannot be reassigned", async () => {
    await assertFails(
      updateDoc(doc(owner.firestore(), "media_items", "seeded-media"), {
        hidden: false,
        familyId: "family-b",
        updatedAt: "attempted-family-change",
      }),
    );
    await assertFails(
      updateDoc(doc(owner.firestore(), "media_items", "seeded-media"), {
        uploadedBy: editorId,
        updatedAt: "attempted-uploader-change",
      }),
    );
    await assertFails(
      updateDoc(doc(owner.firestore(), "media_items", "seeded-media"), {
        createdBy: editorId,
        updatedAt: "attempted-creator-change",
      }),
    );
  });

  await run("what the owner hides is out of everybody else's reach", async () => {
    for (const collection of ["family_members", "media_items"]) {
      const at = (person, id) => doc(person.firestore(), collection, id);
      const content = (uid, hidden) => ({
        familyId, createdBy: uid, uploadedBy: uid, name: "Aunt", title: "Aunt", tags: [],
        status: "processed", aiStatus: "completed", storage: {}, hidden, createdAt: "then", updatedAt: "then",
      });
      const list = (person, ...only) =>
        getDocs(query(
          collectionOf(person.firestore(), collection), where("familyId", "==", familyId), ...only,
        ));
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await setDoc(doc(context.firestore(), collection, "hidden"), content(ownerId, true));
        await setDoc(doc(context.firestore(), collection, "shown"), content(editorId, false));
        const { hidden, ...early } = content(editorId, false);
        await setDoc(doc(context.firestore(), collection, "early"), early);
      });

      for (const relative of [editor, viewer]) {
        await assertSucceeds(getDoc(at(relative, "shown")));
        await assertFails(getDoc(at(relative, "hidden")));
        await assertFails(getDoc(at(relative, "early")));
        await assertFails(list(relative));
        const found = await assertSucceeds(list(relative, where("hidden", "==", false)));
        assert.ok(found.docs.some(({ id }) => id === "shown"));
        assert.ok(!found.docs.some(({ id }) => id === "hidden" || id === "early"));
      }
      await assertFails(list(outsider, where("hidden", "==", false)));
      const all = await assertSucceeds(list(owner));
      assert.ok(all.docs.some(({ id }) => id === "hidden"));
      assert.ok(all.docs.some(({ id }) => id === "early"));

      // A relative neither hides anything nor touches what is hidden.
      await assertFails(updateDoc(at(editor, "shown"), { hidden: true, updatedAt: "now" }));
      await assertFails(updateDoc(at(editor, "hidden"), { hidden: false, updatedAt: "now" }));
      await assertFails(updateDoc(at(editor, "hidden"), { title: "Seen", updatedAt: "now" }));
      await assertFails(deleteDoc(at(editor, "hidden")));
      await assertFails(updateDoc(at(owner, "shown"), { hidden: "yes", updatedAt: "now" }));

      await assertSucceeds(updateDoc(at(editor, "shown"), { hidden: false, updatedAt: "now" }));
      await assertSucceeds(updateDoc(at(owner, "early"), { hidden: false, updatedAt: "now" }));
      await assertSucceeds(getDoc(at(viewer, "early")));
      await assertSucceeds(updateDoc(at(owner, "shown"), { hidden: true, updatedAt: "now" }));
      await assertFails(getDoc(at(editor, "shown")));
      await assertSucceeds(updateDoc(at(owner, "shown"), { hidden: false, updatedAt: "now" }));
      await assertSucceeds(getDoc(at(editor, "shown")));
      for (const id of ["hidden", "shown", "early"]) await assertSucceeds(deleteDoc(at(owner, id)));
    }

    const person = (uid, hidden) => ({
      familyId, createdBy: uid, name: "Aunt", hidden, createdAt: "now", updatedAt: "now",
    });
    const added = (by, id) => doc(by.firestore(), "family_members", id);
    await assertFails(setDoc(added(editor, "kept-back"), person(editorId, true)));
    const { hidden, ...unsaid } = person(editorId, false);
    await assertFails(setDoc(added(editor, "unsaid"), unsaid));
    await assertSucceeds(setDoc(added(owner, "kept-back"), person(ownerId, true)));
    await assertSucceeds(deleteDoc(added(owner, "kept-back")));
  });

  await run("viewer cannot mutate family content", async () => {
    await assertFails(
      updateDoc(doc(viewer.firestore(), "media_items", "seeded-media"), {
        title: "Denied",
        updatedAt: "viewer-attempt",
      }),
    );
    await assertFails(
      updateDoc(doc(viewer.firestore(), "families", familyId), {
        name: "Denied",
        updatedAt: "viewer-attempt",
      }),
    );
  });

  await run("collaborator roles are owner-managed and constrained", async () => {
    await assertFails(
      updateDoc(
        doc(editor.firestore(), "families", familyId, "collaborators", viewerId),
        { role: "editor", updatedAt: "editor-attempt" },
      ),
    );
    await assertFails(
      updateDoc(
        doc(owner.firestore(), "families", familyId, "collaborators", viewerId),
        { role: "owner", updatedAt: "invalid-role" },
      ),
    );
  });

  await run("the retired AI collection and requests are denied", async () => {
    await assertFails(
      setDoc(doc(owner.firestore(), "ai_tasks", "owner-task"), {
        userId: ownerId,
        status: "pending",
        createdAt: "task-created",
        updatedAt: "task-created",
      }),
    );
    for (const aiStatus of ["pending", "restoration_pending"]) {
      await assertFails(
        updateDoc(doc(owner.firestore(), "media_items", "seeded-media"), {
          aiStatus,
          updatedAt: "ai-request",
        }),
      );
    }
  });

  await run("audit and undeclared collections deny client access", async () => {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "audit_events", "seeded-event"), {
        eventType: "fixture",
        actorType: "system",
        actorId: "fixture",
        occurredAt: "fixture-created",
        targetType: "media",
        targetId: "seeded-media",
        metadata: {},
      });
      await setDoc(doc(context.firestore(), "undeclared", "seeded-record"), {
        value: "fixture",
      });
    });

    await assertFails(
      getDoc(doc(owner.firestore(), "audit_events", "seeded-event")),
    );
    await assertSucceeds(
      getDoc(doc(admin.firestore(), "audit_events", "seeded-event")),
    );
    await assertFails(
      getDoc(doc(owner.firestore(), "undeclared", "seeded-record")),
    );
    await assertFails(
      setDoc(doc(owner.firestore(), "audit_events", "client-event"), {
        eventType: "spoof",
        actorId: ownerId,
        occurredAt: "attempted",
      }),
    );
    await assertFails(
      setDoc(doc(owner.firestore(), "undeclared", "record"), {
        value: "denied",
      }),
    );
  });

  const originalObjectPath =
    "families/family-a/media/storage-media/original/photo.jpg";

  await run("viewer cannot upload a reserved original", async () => {
    await assertFails(
      uploadBytes(ref(viewer.storage(), originalObjectPath), new Uint8Array([1, 2, 3]), {
        contentType: "image/jpeg",
      }),
    );
  });

  await run("owner can upload a reserved original", async () => {
    await assertSucceeds(
      uploadBytes(ref(owner.storage(), originalObjectPath), new Uint8Array([1, 2, 3]), {
        contentType: "image/jpeg",
      }),
    );
  });

  await run("original media cannot be overwritten", async () => {
    await assertFails(
      uploadBytes(ref(owner.storage(), originalObjectPath), new Uint8Array([4, 5, 6]), {
        contentType: "image/jpeg",
      }),
    );
  });

  await run("family viewer can read media object but outsider cannot", async () => {
    const objectPath =
      "families/family-a/media/storage-media/original/photo.jpg";
    await assertSucceeds(getBytes(ref(viewer.storage(), objectPath)));
    await assertFails(getBytes(ref(outsider.storage(), objectPath)));
  });

  await run("a hidden file is refused to somebody who knows where it is", async () => {
    const set = (changes) =>
      testEnv.withSecurityRulesDisabled((context) =>
        updateDoc(doc(context.firestore(), "media_items", "storage-media"), changes));
    const original = "families/family-a/media/storage-media/original/photo.jpg";
    const derived = "families/family-a/media/storage-media/derived/1/display.webp";
    await testEnv.withSecurityRulesDisabled((context) =>
      uploadBytes(ref(context.storage(), derived), new Uint8Array([1]), { contentType: "image/webp" }));
    await assertSucceeds(getBytes(ref(viewer.storage(), derived)));
    await set({ hidden: true });
    for (const path of [original, derived]) {
      await assertFails(getBytes(ref(viewer.storage(), path)));
      await assertFails(getBytes(ref(editor.storage(), path)));
      await assertSucceeds(getBytes(ref(owner.storage(), path)));
    }
    await set({ hidden: false });
    await assertSucceeds(getBytes(ref(viewer.storage(), original)));
  });

  await run("original upload rejects a mismatched family reservation", async () => {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "media_items", "family-b-storage"), {
        hidden: false,
        familyId: "family-b",
        createdBy: ownerId,
        uploadedBy: ownerId,
        fileName: "spoof.jpg",
        bytes: 3,
        status: "uploading",
        aiStatus: "waiting",
        storage: {},
        createdAt: "fixture-created",
        updatedAt: "fixture-updated",
      });
    });
    const spoofedPath =
      "families/family-a/media/family-b-storage/original/spoof.jpg";
    await assertFails(
      uploadBytes(
        ref(owner.storage(), spoofedPath),
        new Uint8Array([1, 2, 3]),
        { contentType: "image/jpeg" },
      ),
    );
  });

  await run("original upload enforces image type and size", async () => {
    const attempt = async (mediaId, fileName, bytes, contentType) => {
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await setDoc(doc(context.firestore(), "media_items", mediaId), {
          hidden: false,
          familyId,
          createdBy: ownerId,
          uploadedBy: ownerId,
          fileName,
          bytes,
          status: "uploading",
        });
      });
      const path = `families/family-a/media/${mediaId}/original/${fileName}`;
      return uploadBytes(ref(owner.storage(), path), new Uint8Array(bytes), { contentType });
    };
    await assertFails(attempt("wrong-type", "not-image.txt", 3, "text/plain"));
    await assertFails(attempt("oversized", "large.jpg", 10 * 1024 * 1024 + 1, "image/jpeg"));
    await assertSucceeds(attempt("largest", "large.jpg", 10 * 1024 * 1024, "image/jpeg"));
  });

  await run("clients cannot write processor-owned derivatives", async () => {
    const derivativePath =
      "families/family-a/media/storage-media/derived/source-generation/display.webp";
    await assertFails(
      uploadBytes(
        ref(owner.storage(), derivativePath),
        new Uint8Array([1, 2, 3]),
        { contentType: "image/webp" },
      ),
    );
  });

  await run("photos that no family would count can't be added", async () => {
    // Earlier clients could write here. What they left can be seen and removed.
    const memberPath = "families/family-a/members/editor-person/photo.jpg";
    const profilePath = "users/owner/profile/avatar.jpg";
    const photo = [new Uint8Array([1, 2, 3]), { contentType: "image/jpeg" }];
    await assertFails(uploadBytes(ref(owner.storage(), memberPath), ...photo));
    await assertFails(uploadBytes(ref(owner.storage(), profilePath), ...photo));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await uploadBytes(ref(context.storage(), memberPath), ...photo);
      await uploadBytes(ref(context.storage(), profilePath), ...photo);
    });

    await assertSucceeds(getBytes(ref(viewer.storage(), memberPath)));
    await assertFails(getBytes(ref(outsider.storage(), memberPath)));
    await assertFails(deleteObject(ref(viewer.storage(), memberPath)));
    await assertSucceeds(deleteObject(ref(editor.storage(), memberPath)));
    await assertFails(getBytes(ref(outsider.storage(), profilePath)));
    await assertSucceeds(getBytes(ref(owner.storage(), profilePath)));
    await assertSucceeds(deleteObject(ref(owner.storage(), profilePath)));
  });

  await run("the retired AI staging path is denied", async () => {
    const stagingPath = "ai-processing/owner/task-a/input.jpg";
    await assertFails(
      uploadBytes(
        ref(owner.storage(), stagingPath),
        new Uint8Array([1, 2, 3]),
        { contentType: "image/jpeg" },
      ),
    );
  });

  await run("managed public assets require authentication to read and admin to write", async () => {
    const publicPath = "public/release/banner.webp";
    await assertFails(
      uploadBytes(
        ref(owner.storage(), publicPath),
        new Uint8Array([1, 2, 3]),
        { contentType: "image/webp" },
      ),
    );
    await assertSucceeds(
      uploadBytes(
        ref(admin.storage(), publicPath),
        new Uint8Array([1, 2, 3]),
        { contentType: "image/webp" },
      ),
    );
    await assertFails(getBytes(ref(anonymous.storage(), publicPath)));
    await assertSucceeds(getBytes(ref(owner.storage(), publicPath)));
    await assertFails(deleteObject(ref(owner.storage(), publicPath)));
    await assertSucceeds(deleteObject(ref(admin.storage(), publicPath)));
  });

  await run("family original deletion follows write roles", async () => {
    await assertFails(
      deleteObject(ref(viewer.storage(), originalObjectPath)),
    );
    await assertSucceeds(
      deleteObject(ref(editor.storage(), originalObjectPath)),
    );
  });

  await testEnv.cleanup();

  if (failures > 0) {
    console.error(`${failures} Firebase Security Rules test(s) failed.`);
    process.exitCode = 1;
  } else {
    console.log("All Firebase Security Rules tests passed.");
  }
}

main().catch(async (error) => {
  console.error(error);
  if (testEnv) await testEnv.cleanup();
  process.exitCode = 1;
});
