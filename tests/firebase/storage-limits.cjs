// Contract coverage target: docs/data-contract.md (v3.0.0)
// How much a family can keep, and every way around it we could think of.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");
const {
  collection,
  deleteDoc,
  doc,
  documentId,
  endAt,
  getDoc,
  getDocs,
  increment,
  orderBy,
  query,
  serverTimestamp,
  setDoc,
  startAt,
  Timestamp,
  updateDoc,
  where,
  writeBatch,
} = require("firebase/firestore");
const { ref, uploadBytes } = require("firebase/storage");
const { reservePhoto } = require("./reserve-photo.cjs");

const MB = 1000 * 1000;
const FREE = 1000 * MB;
const PLAN = 25 * FREE;
const DAY = 24 * 60 * 60 * 1000;
const familyId = "family-s";
const otherFamilyId = "family-t";
let testEnv;
let failures = 0;

// One batch can only name documents of one connection, so each person keeps theirs.
const connections = new Map();
const db = (uid) => {
  if (!connections.has(uid)) connections.set(uid, testEnv.authenticatedContext(uid).firestore());
  return connections.get(uid);
};
const inDays = (days) => Timestamp.fromMillis(Date.now() + days * DAY);

async function run(name, test) {
  await testEnv.clearFirestore();
  await seed();
  try {
    await test();
    console.log(`PASS ${name}`);
  } catch (error) {
    failures += 1;
    console.error(`FAIL ${name}`);
    console.error(error);
  }
}

async function asServer(write) {
  await testEnv.withSecurityRulesDisabled((context) => write(context.firestore()));
}

async function seed() {
  await asServer(async (server) => {
    const family = (id, ownerId, ...others) =>
      setDoc(doc(server, "families", id), {
        name: id,
        ownerId,
        createdBy: ownerId,
        collaboratorIds: [ownerId, ...others],
      });
    await family(familyId, "owner", "editor", "viewer");
    await family(otherFamilyId, "stranger");
    for (const role of ["editor", "viewer"]) {
      await setDoc(doc(server, "families", familyId, "collaborators", role), {
        userId: role,
        role,
        status: "active",
      });
    }
  });
}

const photo = (uid, changes = {}) => ({
  familyId,
  hidden: false,
  createdBy: uid,
  uploadedBy: uid,
  title: "",
  status: "uploading",
  aiStatus: "waiting",
  storage: {},
  fileName: "photo.jpg",
  bytes: 4 * MB,
  createdAt: serverTimestamp(),
  updatedAt: serverTimestamp(),
  ...changes,
});

const reserve = (uid, id, changes) => reservePhoto(db(uid), id, photo(uid, changes));

/** Deletes a photo and gives its space back, the way the app does. */
function remove(uid, id, bytes = 4 * MB) {
  const batch = writeBatch(db(uid));
  batch.delete(doc(db(uid), "media_items", id));
  batch.set(
    doc(db(uid), "family_usage", familyId),
    { bytes: increment(-bytes), mediaId: id, updatedAt: serverTimestamp() },
    { merge: true },
  );
  return batch.commit();
}

const used = (bytes, id = familyId) =>
  asServer((server) =>
    setDoc(doc(server, "family_usage", id), { bytes, mediaId: "earlier", updatedAt: inDays(-1) }),
  );

const pays = (expiresAt) =>
  asServer((server) =>
    setDoc(doc(server, "family_entitlements", familyId), { plan: "family", expiresAt }),
  );

async function assertUsed(bytes) {
  await asServer(async (server) => {
    const usage = await getDoc(doc(server, "family_usage", familyId));
    assert.equal(usage.data()?.bytes, bytes);
  });
}

/**
 * Google refuses a Storage request whose rule reads more than two Firestore
 * documents, and its emulator lets it pass. So count them in the text.
 */
function documentsReadBy(rules) {
  const source = rules.replace(/\/\/.*$/gm, "");
  const bodies = new Map();
  for (const [, name, body] of source.matchAll(/function (\w+)\([^)]*\) \{([\s\S]*?)\n {4}\}/g)) {
    bodies.set(name, body);
  }
  const reads = (text, seen = new Set()) => {
    const found = new Set(text.match(/firestore\.(?:get|exists)\([^\n]*/g) ?? []);
    for (const [, name] of text.matchAll(/(\w+)\(/g)) {
      if (!bodies.has(name) || seen.has(name)) continue;
      for (const read of reads(bodies.get(name), new Set([...seen, name]))) found.add(read);
    }
    return found;
  };
  return [...source.matchAll(/allow ([\w, ]+):([^;]*);/g)].map(([, action, condition]) => ({
    action,
    count: reads(condition).size,
  }));
}

async function main() {
  testEnv = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || "demo-aevum",
    firestore: { rules: fs.readFileSync("firestore.rules", "utf8") },
    storage: { rules: fs.readFileSync("storage.rules", "utf8") },
  });

  await run("the app and the server use the same numbers", async () => {
    const swift = fs.readFileSync("ios/Aevum/Domain/FamilyPlan.swift", "utf8");
    const rules = fs.readFileSync("firestore.rules", "utf8");
    const inSwift = (name) =>
      Number(swift.match(new RegExp(`static let ${name} = ([\\d_]+)`))[1].replaceAll("_", ""));
    const inRules = (name) =>
      Number(rules.match(new RegExp(`function ${name}\\(\\) \\{ return (\\d+); \\}`))[1]);
    assert.equal(inSwift("free"), inRules("freeBytes"));
    assert.equal(inSwift("withPlan"), inRules("planBytes"));
    assert.equal(inRules("freeBytes"), FREE);
    assert.equal(inRules("planBytes"), PLAN);
  });

  await run("no storage rule reads more than two documents", async () => {
    const counts = documentsReadBy(fs.readFileSync("storage.rules", "utf8"));
    assert.ok(counts.length > 10, "The rules were not read");
    assert.ok(counts.some(({ count }) => count === 2), "No read was found");
    for (const { action, count } of counts) assert.ok(count <= 2, `${action} reads ${count}`);
  });

  await run("adding and deleting photos moves the count", async () => {
    await assertSucceeds(reserve("owner", "one"));
    await assertUsed(4 * MB);
    await assertSucceeds(reserve("editor", "two", { bytes: 6 * MB }));
    await assertUsed(10 * MB);
    await assertSucceeds(remove("editor", "one"));
    await assertUsed(6 * MB);
    const usage = (uid) => getDoc(doc(db(uid), "family_usage", familyId));
    await assertSucceeds(usage("viewer"));
    await assertFails(usage("stranger"));
  });

  await run("a viewer and a stranger can't add or count anything", async () => {
    for (const uid of ["viewer", "stranger"]) {
      await assertFails(reserve(uid, "one"));
      await assertFails(
        setDoc(doc(db(uid), "family_usage", familyId), {
          bytes: 0, mediaId: "one", updatedAt: serverTimestamp(),
        }),
      );
    }
  });

  await run("a free family stops at its limit, to the byte", async () => {
    await used(FREE - 4 * MB);
    await assertFails(reserve("owner", "one", { bytes: 4 * MB + 1 }));
    await assertSucceeds(reserve("owner", "one"));
    await assertUsed(FREE);
    await assertFails(reserve("owner", "two", { bytes: 1 }));
    await assertSucceeds(remove("owner", "one"));
    await assertSucceeds(reserve("owner", "two"));
  });

  await run("the plan makes room for everybody in the family", async () => {
    await used(FREE);
    await assertFails(reserve("editor", "one"));
    await pays(inDays(30));
    await assertSucceeds(reserve("editor", "one"));
    await used(PLAN - 4 * MB);
    await assertSucceeds(reserve("owner", "two"));
    await assertFails(reserve("owner", "three", { bytes: 1 }));
  });

  await run("after a plan ends everything stays, and nothing can be added", async () => {
    await pays(inDays(30));
    await assertSucceeds(reserve("owner", "one"));
    await pays(inDays(-1));
    await used(5 * FREE);
    await assertFails(reserve("owner", "two"));
    await assertSucceeds(getDoc(doc(db("viewer"), "media_items", "one")));
    await assertSucceeds(updateDoc(doc(db("editor"), "media_items", "one"), { title: "Kept" }));
    await assertSucceeds(remove("owner", "one"));
    await assertUsed(5 * FREE - 4 * MB);
  });

  await run("two relatives adding at once are both counted", async () => {
    await Promise.all([reserve("owner", "one"), reserve("editor", "two"), reserve("owner", "three")]);
    await assertUsed(12 * MB);
  });

  await run("a photo can't be added without being counted", async () => {
    const add = (id, changes) => setDoc(doc(db("owner"), "media_items", id), photo("owner", changes));
    await assertFails(add("one"));
    await assertSucceeds(reserve("owner", "one"));
    // A second photo can't ride along on the first one's count.
    await assertFails(add("two"));
    // Nor can the same record be made again, larger, after a silent deletion.
    await assertSucceeds(deleteDoc(doc(db("owner"), "media_items", "one")));
    await assertFails(add("one", { bytes: 9 * MB }));
    await assertUsed(4 * MB);

    const batch = writeBatch(db("owner"));
    for (const id of ["three", "four"]) {
      batch.set(doc(db("owner"), "media_items", id), photo("owner"));
    }
    batch.set(doc(db("owner"), "family_usage", familyId), {
      bytes: 8 * MB, mediaId: "three", updatedAt: serverTimestamp(),
    });
    await assertFails(batch.commit());
  });

  await run("a photo can't be counted as less than it is", async () => {
    const add = (bytes, counted, extra = {}) => {
      const batch = writeBatch(db("owner"));
      batch.set(doc(db("owner"), "media_items", "one"), photo("owner", { bytes }));
      batch.set(doc(db("owner"), "family_usage", familyId), {
        bytes: counted, mediaId: "one", updatedAt: serverTimestamp(), ...extra,
      });
      return batch.commit();
    };
    await assertFails(add(4 * MB, 1));
    await assertFails(add(4 * MB, 0));
    await assertFails(add(-4 * MB, -4 * MB));
    await assertFails(add(0, 0));
    await assertFails(add(0.5, 0.5));
    await assertFails(add("4", 4));
    await assertFails(add(10 * 1024 * 1024 + 1, 10 * 1024 * 1024 + 1));
    await assertFails(add(4 * MB, 4 * MB, { limit: PLAN }));
    await assertFails(add(4 * MB, 4 * MB, { updatedAt: inDays(-1) }));
    await assertSucceeds(add(4 * MB, 4 * MB));
    await assertFails(updateDoc(doc(db("owner"), "media_items", "one"), { bytes: 1 }));
    await assertFails(updateDoc(doc(db("owner"), "media_items", "one"), { fileName: "b.jpg" }));
  });

  await run("space only comes back with the photo it belonged to", async () => {
    await assertSucceeds(reserve("owner", "one"));
    await assertSucceeds(reserve("owner", "two"));
    const usage = doc(db("owner"), "family_usage", familyId);
    const count = (bytes, mediaId) =>
      setDoc(usage, { bytes, mediaId, updatedAt: serverTimestamp() });
    await assertFails(count(0, "one"));
    await assertFails(count(4 * MB, "one"));
    await assertFails(count(4 * MB, "never-there"));
    await assertFails(remove("owner", "one", 8 * MB));
    await assertFails(remove("viewer", "one"));
    await assertFails(deleteDoc(usage));
    await assertUsed(8 * MB);

    // A photo from another family gives nothing back here.
    await asServer((server) =>
      setDoc(doc(server, "media_items", "theirs"), {
        ...photo("stranger"), familyId: otherFamilyId,
      }),
    );
    await assertFails(remove("owner", "theirs"));
  });

  // Firestore sends a write again when its answer got lost, and then the rules refuse
  // it. The app tells the two apart by looking for the photo.
  await run("a deletion sent twice is refused, and the photo can be seen to be gone", async () => {
    const find = (uid, id) =>
      getDocs(query(
        collection(db(uid), "media_items"), where("familyId", "==", familyId),
        orderBy(documentId()), startAt(id), endAt(id),
      ));
    await assertSucceeds(reserve("owner", "one"));
    assert.equal((await assertSucceeds(find("owner", "one"))).size, 1);
    await assertFails(reserve("owner", "one"));
    await assertUsed(4 * MB);
    await assertSucceeds(remove("owner", "one"));
    await assertFails(remove("owner", "one"));
    await assertUsed(0);
    assert.equal((await assertSucceeds(find("owner", "one"))).size, 0);
    await assertFails(find("stranger", "one"));
  });

  await run("a photo from before limits can still be deleted", async () => {
    await asServer(async (server) => {
      const { bytes, fileName, ...old } = photo("owner", { status: "processed" });
      await setDoc(doc(server, "media_items", "old"), old);
    });
    await assertSucceeds(deleteDoc(doc(db("owner"), "media_items", "old")));
  });

  await run("an archive can't be made again to start at zero", async () => {
    const usage = (uid) => doc(db(uid), "family_usage", familyId);
    const family = {
      name: "Again", ownerId: "owner", createdBy: "owner", collaboratorIds: ["owner"],
    };
    await assertSucceeds(reserve("owner", "one"));
    await assertFails(deleteDoc(usage("owner")));
    await assertSucceeds(deleteDoc(doc(db("owner"), "families", familyId)));
    await assertFails(setDoc(doc(db("owner"), "families", familyId), family));
  });

  await run("an emptied archive leaves nothing behind", async () => {
    const usage = (uid) => doc(db(uid), "family_usage", familyId);
    await assertSucceeds(reserve("owner", "one"));
    await assertSucceeds(remove("owner", "one"));
    await assertFails(deleteDoc(usage("editor")));
    await assertSucceeds(deleteDoc(usage("owner")));
    await assertSucceeds(deleteDoc(doc(db("owner"), "families", familyId)));
  });

  await run("an upload is the one file that was reserved", async () => {
    const upload = (uid, id, fileName, size, contentType = "image/jpeg") =>
      uploadBytes(
        ref(
          testEnv.authenticatedContext(uid).storage(),
          `families/${familyId}/media/${id}/original/${fileName}`,
        ),
        new Uint8Array(size),
        { contentType },
      );
    await assertSucceeds(reserve("editor", "one", { bytes: 1000 }));
    await assertFails(upload("editor", "one", "photo.jpg", 1001));
    await assertFails(upload("editor", "one", "photo.jpg", 999));
    await assertFails(upload("editor", "one", "second.jpg", 1000));
    await assertFails(upload("owner", "one", "photo.jpg", 1000));
    await assertFails(upload("editor", "nothing-reserved", "photo.jpg", 1000));
    await assertSucceeds(upload("editor", "one", "photo.jpg", 1000));

    // A recording is fine, and a film or a program is not.
    await assertSucceeds(reserve("editor", "told", { bytes: 1000, fileName: "story.m4a" }));
    await assertFails(upload("editor", "told", "story.m4a", 1000, "video/mp4"));
    await assertFails(upload("editor", "told", "story.m4a", 1000, "audio/mp4; charset=x"));
    await assertSucceeds(upload("editor", "told", "story.m4a", 1000, "audio/mp4"));

    // Somebody who was removed can't finish what they had reserved.
    await assertSucceeds(reserve("editor", "two", { bytes: 1000 }));
    await asServer((server) =>
      updateDoc(doc(server, "families", familyId), { collaboratorIds: ["owner"] }),
    );
    await assertFails(upload("editor", "two", "photo.jpg", 1000));
  });

  await testEnv.cleanup();
  if (failures > 0) {
    console.error(`${failures} storage limit test(s) failed.`);
    process.exitCode = 1;
  } else {
    console.log("All storage limit tests passed.");
  }
}

main().catch(async (error) => {
  console.error(error);
  if (testEnv) await testEnv.cleanup();
  process.exitCode = 1;
});
