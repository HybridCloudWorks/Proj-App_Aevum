// Contract coverage target: docs/data-contract.md (v4.3.0)
// Invitations, leaving, ownership handover and paid status.
const fs = require("node:fs");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");
const {
  arrayRemove,
  arrayUnion,
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  serverTimestamp,
  setDoc,
  Timestamp,
  updateDoc,
  where,
  writeBatch,
} = require("firebase/firestore");

const DAY = 24 * 60 * 60 * 1000;
const familyId = "family-m";
const otherFamilyId = "family-n";
const code = "ABCDEFGH23456789";
let testEnv;
let failures = 0;

const db = (uid) => testEnv.authenticatedContext(uid).firestore();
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
    const collaborator = (uid, role) =>
      setDoc(doc(server, "families", familyId, "collaborators", uid), {
        userId: uid,
        displayName: uid,
        role,
        status: "active",
        invitedBy: "owner",
        createdAt: inDays(-10),
        updatedAt: inDays(-10),
      });
    await setDoc(doc(server, "families", familyId), {
      name: "Rivera",
      ownerId: "owner",
      ownerName: "Owner",
      createdBy: "owner",
      collaboratorIds: ["owner", "editor", "viewer"],
      createdAt: inDays(-10),
      updatedAt: inDays(-10),
    });
    await collaborator("editor", "editor");
    await collaborator("viewer", "viewer");
    await setDoc(doc(server, "families", otherFamilyId), {
      name: "Okafor",
      ownerId: "stranger",
      createdBy: "stranger",
      collaboratorIds: ["stranger"],
      createdAt: inDays(-10),
      updatedAt: inDays(-10),
    });
    await setDoc(doc(server, "family_invitations", code), invitation("viewer", 7, inDays(0)));
  });
}

function invitation(role, days, createdAt = serverTimestamp()) {
  return {
    familyId,
    familyName: "Rivera",
    role,
    status: "pending",
    createdBy: "owner",
    createdAt,
    expiresAt: inDays(days),
  };
}

// The exact batch the iPhone app sends when somebody accepts an invitation.
function accept(uid, overrides = {}) {
  const store = db(uid);
  const batch = writeBatch(store);
  const target = overrides.familyId || familyId;
  const invitationId = overrides.code || code;
  if (!overrides.skipInvitation) {
    batch.update(doc(store, "family_invitations", invitationId), {
      status: "accepted",
      acceptedBy: uid,
      acceptedAt: serverTimestamp(),
    });
  }
  if (!overrides.skipFamily) {
    batch.update(doc(store, "families", target), {
      collaboratorIds: arrayUnion(...(overrides.add || [uid])),
      updatedAt: serverTimestamp(),
      ...overrides.family,
    });
  }
  if (!overrides.skipCollaborator) {
    batch.set(doc(store, "families", target, "collaborators", uid), {
      userId: uid,
      displayName: "New Relative",
      role: "viewer",
      status: "active",
      invitedBy: "owner",
      invitationId,
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
      ...overrides.collaborator,
    });
  }
  return batch.commit();
}

function handOver(from, to, overrides = {}) {
  const store = db(from);
  const batch = writeBatch(store);
  batch.update(doc(store, "families", familyId), {
    ownerId: to,
    ownerName: to,
    updatedAt: serverTimestamp(),
    ...overrides.family,
  });
  if (!overrides.keepNewOwnerRole) {
    batch.delete(doc(store, "families", familyId, "collaborators", to));
  }
  if (!overrides.dropOldOwner) {
    batch.set(doc(store, "families", familyId, "collaborators", from), {
      userId: from,
      displayName: from,
      role: "editor",
      status: "active",
      invitedBy: from,
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    });
  }
  return batch.commit();
}

function leave(uid, overrides = {}) {
  const store = db(uid);
  const batch = writeBatch(store);
  batch.update(doc(store, "families", familyId), {
    collaboratorIds: arrayRemove(overrides.remove || uid),
    updatedAt: serverTimestamp(),
  });
  if (!overrides.keepRole) {
    batch.delete(doc(store, "families", familyId, "collaborators", uid));
  }
  return batch.commit();
}

async function main() {
  testEnv = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || "demo-aevum",
    firestore: { rules: fs.readFileSync("firestore.rules", "utf8") },
  });

  // ---- Creating, reading and withdrawing invitations ----------------------
  await run("only the owner creates invitations", async () => {
    const create = (uid, id, data) =>
      setDoc(doc(db(uid), "family_invitations", id), data);
    await assertSucceeds(create("owner", "0000111122223333", invitation("editor", 7)));
    await assertFails(
      create("editor", "1000111122223333", { ...invitation("viewer", 7), createdBy: "editor" }),
    );
    await assertFails(
      create("stranger", "2000111122223333", { ...invitation("viewer", 7), createdBy: "stranger" }),
    );
  });

  await run("invitations are constrained in code, role, life and fields", async () => {
    const create = (id, data) =>
      setDoc(doc(db("owner"), "family_invitations", id), data);
    await assertFails(create("SHORT", invitation("viewer", 7)));
    await assertFails(create("0000111122223333", invitation("owner", 7)));
    await assertFails(create("0000111122223333", invitation("viewer", 30)));
    await assertFails(create("0000111122223333", invitation("viewer", -1)));
    await assertFails(create("0000111122223333", { ...invitation("viewer", 7), familyName: "Bank" }));
    await assertFails(create("0000111122223333", { ...invitation("viewer", 7), extra: true }));
    await assertFails(create("0000111122223333", { ...invitation("viewer", 7), status: "accepted" }));
  });

  await run("a pending code can be read by its holder but never listed", async () => {
    await assertSucceeds(getDoc(doc(db("newcomer"), "family_invitations", code)));
    await assertFails(
      getDoc(doc(testEnv.unauthenticatedContext().firestore(), "family_invitations", code)),
    );
    const listFor = (uid) =>
      getDocs(
        query(collection(db(uid), "family_invitations"), where("familyId", "==", familyId)),
      );
    await assertFails(listFor("newcomer"));
    await assertFails(listFor("editor"));
    await assertSucceeds(listFor("owner"));
  });

  await run("only the owner withdraws an invitation, and it then stops working", async () => {
    await assertFails(deleteDoc(doc(db("editor"), "family_invitations", code)));
    await assertSucceeds(deleteDoc(doc(db("owner"), "family_invitations", code)));
    await assertFails(accept("newcomer"));
  });

  // ---- Accepting ----------------------------------------------------------
  await run("accepting gives exactly the invited role", async () => {
    await assertFails(getDoc(doc(db("newcomer"), "families", familyId)));
    await assertSucceeds(accept("newcomer"));
    await assertSucceeds(getDoc(doc(db("newcomer"), "families", familyId)));
    await assertFails(
      setDoc(doc(db("newcomer"), "family_members", "person"), {
        hidden: false,
        familyId,
        createdBy: "newcomer",
        name: "Denied",
        createdAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      }),
    );
  });

  await run("a code works once", async () => {
    await assertSucceeds(accept("newcomer"));
    await assertFails(accept("second"));
    await assertFails(getDoc(doc(db("second"), "family_invitations", code)));
  });

  await run("an expired code does not work", async () => {
    await asServer((server) =>
      updateDoc(doc(server, "family_invitations", code), { expiresAt: inDays(-1) }),
    );
    await assertFails(getDoc(doc(db("newcomer"), "family_invitations", code)));
    await assertFails(accept("newcomer"));
  });

  await run("accepting cannot be bent into something else", async () => {
    await assertFails(accept("newcomer", { collaborator: { role: "editor" } }));
    await assertFails(accept("newcomer", { collaborator: { invitedBy: "newcomer" } }));
    await assertFails(accept("newcomer", { family: { ownerId: "newcomer" } }));
    await assertFails(accept("newcomer", { family: { name: "Mine" } }));
    await assertFails(accept("newcomer", { add: ["newcomer", "friend"] }));
    await assertFails(accept("newcomer", { familyId: otherFamilyId }));
    await assertFails(accept("newcomer", { skipInvitation: true }));
    await assertFails(accept("newcomer", { skipCollaborator: true }));
    await assertFails(accept("newcomer", { skipFamily: true }));
    await assertFails(accept("newcomer", { skipFamily: true, skipCollaborator: true }));
  });

  await run("a viewer cannot use a code to change their own role", async () => {
    await asServer((server) =>
      updateDoc(doc(server, "family_invitations", code), { role: "editor" }),
    );
    await assertFails(accept("viewer", { collaborator: { role: "editor" } }));
  });

  await run("a used code does not let a removed person back in", async () => {
    await assertSucceeds(accept("newcomer"));
    const store = db("owner");
    const batch = writeBatch(store);
    batch.update(doc(store, "families", familyId), {
      collaboratorIds: arrayRemove("newcomer"),
      updatedAt: serverTimestamp(),
    });
    batch.delete(doc(store, "families", familyId, "collaborators", "newcomer"));
    await assertSucceeds(batch.commit());
    await assertFails(getDoc(doc(db("newcomer"), "families", familyId)));
    await assertFails(accept("newcomer"));
    await assertFails(accept("newcomer", { skipInvitation: true }));
  });

  // ---- Seeing who has access, and leaving ---------------------------------
  await run("everyone in the family sees who has access, outsiders do not", async () => {
    const people = (uid) =>
      getDocs(collection(db(uid), "families", familyId, "collaborators"));
    await assertSucceeds(people("viewer"));
    await assertSucceeds(people("owner"));
    await assertFails(people("stranger"));
  });

  await run("a collaborator can leave but only for themselves", async () => {
    await assertFails(leave("viewer", { remove: "editor" }));
    await assertFails(leave("viewer", { keepRole: true }));
    await assertFails(leave("owner"));
    await assertSucceeds(leave("viewer"));
    await assertFails(getDoc(doc(db("viewer"), "families", familyId)));
  });

  // ---- Ownership handover -------------------------------------------------
  await run("the owner can hand the archive to an active relative", async () => {
    await assertSucceeds(handOver("owner", "viewer"));
    await assertSucceeds(
      updateDoc(doc(db("viewer"), "families", familyId), {
        name: "Renamed by the new owner",
        updatedAt: serverTimestamp(),
      }),
    );
    // The old owner is now an editor: content yes, membership no.
    await assertSucceeds(
      setDoc(doc(db("owner"), "family_members", "person"), {
        hidden: false,
        familyId,
        createdBy: "owner",
        name: "Allowed",
        createdAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      }),
    );
    await assertFails(deleteDoc(doc(db("owner"), "families", familyId)));
    await assertSucceeds(leave("owner"));
  });

  await run("a handover is all or nothing, and only the owner's to make", async () => {
    await assertFails(handOver("owner", "stranger"));
    await assertFails(handOver("editor", "editor"));
    await assertFails(handOver("editor", "viewer"));
    await assertFails(handOver("owner", "viewer", { keepNewOwnerRole: true }));
    await assertFails(handOver("owner", "viewer", { dropOldOwner: true }));
    await assertFails(handOver("owner", "viewer", { family: { createdBy: "viewer" } }));
  });

  // ---- Comments, reports and blocking --------------------------------------
  const seedContent = (hidden = false) =>
    asServer(async (server) => {
      const content = { familyId, hidden, createdBy: "owner", createdAt: inDays(-1) };
      await setDoc(doc(server, "media_items", "photo"), content);
      await setDoc(doc(server, "family_members", "person"), content);
      await setDoc(doc(server, "media_items", "theirs"), { ...content, familyId: otherFamilyId });
    });
  const comment = (uid, changes = {}) => ({
    familyId, aboutKind: "item", aboutId: "photo", text: "That was a warm day", hidden: false,
    createdBy: uid, createdAt: serverTimestamp(), ...changes,
  });
  const say = (uid, changes, id = `${uid}-says`) =>
    setDoc(doc(db(uid), "family_comments", id), comment(uid, changes));

  await run("everybody in the family can comment, in their own name", async () => {
    await seedContent();
    for (const uid of ["owner", "editor", "viewer"]) await assertSucceeds(say(uid));
    await assertSucceeds(say("viewer", { aboutKind: "person", aboutId: "person" }, "about-person"));
    await assertFails(say("stranger"));
    await assertFails(say("viewer", { createdBy: "editor" }, "x"));
    await assertFails(say("viewer", { text: "" }, "x"));
    await assertFails(say("viewer", { text: "x".repeat(2001) }, "x"));
    await assertFails(say("viewer", { createdAt: inDays(-1) }, "x"));
    await assertFails(say("viewer", { aboutId: "nothing" }, "x"));
    await assertFails(say("viewer", { aboutId: "theirs" }, "x"));
    await assertFails(say("viewer", { hidden: true }, "x"));
    await assertFails(say("viewer", { author: "Owner" }, "x"));
    await assertFails(updateDoc(doc(db("viewer"), "family_comments", "viewer-says"), { text: "Other" }));
    const list = (uid, ...only) =>
      getDocs(query(collection(db(uid), "family_comments"), where("familyId", "==", familyId), ...only));
    await assertSucceeds(list("owner"));
    await assertSucceeds(list("viewer", where("hidden", "==", false)));
    await assertFails(list("viewer"));
    await assertFails(list("stranger", where("hidden", "==", false)));
  });

  await run("a comment goes with its author, the owner or its subject", async () => {
    await seedContent();
    await assertSucceeds(say("viewer"));
    await assertSucceeds(say("editor"));
    const at = (uid, id) => doc(db(uid), "family_comments", id);
    await assertFails(deleteDoc(at("viewer", "editor-says")));
    await assertFails(deleteDoc(at("editor", "viewer-says")));
    await assertSucceeds(deleteDoc(at("viewer", "viewer-says")));
    await assertSucceeds(deleteDoc(at("owner", "editor-says")));
    await assertSucceeds(say("viewer"));
    // Deleting an account starts with everything that person said, in any family.
    const mine = await assertSucceeds(getDocs(query(
      collection(db("viewer"), "family_comments"), where("createdBy", "==", "viewer"),
    )));
    if (mine.size !== 1) throw new Error("The comment wasn't found");
    await asServer((server) => deleteDoc(doc(server, "media_items", "photo")));
    await assertFails(deleteDoc(at("stranger", "viewer-says")));
    await assertSucceeds(deleteDoc(at("editor", "viewer-says")));
  });

  await run("a comment is as hidden as what it is about", async () => {
    await seedContent();
    await assertSucceeds(say("editor"));
    const at = (uid) => doc(db(uid), "family_comments", "editor-says");
    await assertFails(updateDoc(at("editor"), { hidden: true }));
    await assertFails(updateDoc(at("owner"), { text: "Changed" }));
    await assertSucceeds(updateDoc(at("owner"), { hidden: true }));
    await assertFails(getDoc(at("viewer")));
    await assertSucceeds(getDoc(at("owner")));
    await seedContent(true);
    await assertFails(say("viewer"));
    await assertFails(say("viewer", { hidden: true }));
    await assertFails(say("owner"));
    await assertSucceeds(say("owner", { hidden: true }));
  });

  await run("a report reaches the owner and nobody else", async () => {
    const report = (uid, changes = {}, id = uid) =>
      setDoc(doc(db(uid), "family_reports", id), {
        familyId, kind: "comment", targetId: "c", reason: "hurtful", note: "", reportedBy: uid,
        createdAt: serverTimestamp(), ...changes,
      });
    await assertSucceeds(report("viewer"));
    await assertFails(report("stranger"));
    await assertFails(report("viewer", { reportedBy: "editor" }, "x"));
    await assertFails(report("viewer", { reason: "boring" }, "x"));
    await assertFails(report("viewer", { note: "x".repeat(501) }, "x"));
    const at = (uid) => doc(db(uid), "family_reports", "viewer");
    await assertFails(getDoc(at("editor")));
    await assertFails(getDoc(at("stranger")));
    await assertFails(updateDoc(at("viewer"), { reason: "other" }));
    await assertFails(deleteDoc(at("editor")));
    await assertSucceeds(getDoc(at("viewer")));
    await assertSucceeds(getDocs(query(
      collection(db("owner"), "family_reports"), where("familyId", "==", familyId),
    )));
    await assertFails(getDocs(query(
      collection(db("editor"), "family_reports"), where("familyId", "==", familyId),
    )));
    await assertSucceeds(getDocs(query(
      collection(db("viewer"), "family_reports"), where("reportedBy", "==", "viewer"),
    )));
    await assertSucceeds(deleteDoc(at("owner")));
  });

  await run("whom somebody blocks is theirs to know", async () => {
    const at = (uid, of, member = "editor") => doc(db(uid), "users", of, "blocked", member);
    const when = { createdAt: serverTimestamp() };
    await assertSucceeds(setDoc(at("viewer", "viewer"), when));
    await assertFails(setDoc(at("viewer", "editor"), when));
    await assertFails(setDoc(at("viewer", "viewer", "viewer"), when));
    await assertFails(getDoc(at("editor", "viewer")));
    await assertFails(getDoc(at("owner", "viewer")));
    await assertSucceeds(getDocs(collection(db("viewer"), "users", "viewer", "blocked")));
    await assertSucceeds(deleteDoc(at("viewer", "viewer")));
  });

  // ---- Passing the archive on after a long silence -------------------------
  const plan = (uid) => doc(db(uid), "family_successions", familyId);
  const names = (heirId, changes = {}) => ({
    heirId, silenceDays: 365, lastSeenAt: serverTimestamp(), askedAt: null, ...changes,
  });
  const silent = (lastSeen, asked) =>
    asServer((server) =>
      setDoc(doc(server, "family_successions", familyId), {
        heirId: "viewer",
        silenceDays: 365,
        lastSeenAt: inDays(-lastSeen),
        askedAt: asked === undefined ? null : inDays(-asked),
      }));
  // The exact batch the app sends when a relative takes the archive over.
  function takeOver(uid, overrides = {}) {
    const store = db(uid);
    const batch = writeBatch(store);
    batch.update(doc(store, "families", familyId), {
      ownerId: uid, ownerName: uid, updatedAt: serverTimestamp(), ...overrides.family,
    });
    batch.delete(doc(store, "families", familyId, "collaborators", uid));
    if (!overrides.dropOldOwner) {
      batch.set(doc(store, "families", familyId, "collaborators", "owner"), {
        userId: "owner", displayName: "Owner", role: "editor", status: "active", invitedBy: uid,
        createdAt: serverTimestamp(), updatedAt: serverTimestamp(), ...overrides.collaborator,
      });
    }
    if (!overrides.keepPlan) batch.delete(doc(store, "family_successions", familyId));
    return batch.commit();
  }

  await run("only the owner names who gets the archive, and only a relative", async () => {
    for (const uid of ["editor", "viewer", "stranger"]) {
      await assertFails(setDoc(plan(uid), names(uid)));
      await assertFails(setDoc(plan(uid), names("viewer")));
    }
    await assertFails(setDoc(plan("owner"), names("owner")));
    await assertFails(setDoc(plan("owner"), names("stranger")));
    await assertFails(setDoc(plan("owner"), names("viewer", { silenceDays: 1 })));
    await assertFails(setDoc(plan("owner"), names("viewer", { lastSeenAt: inDays(-400) })));
    await assertFails(setDoc(plan("owner"), names("viewer", { askedAt: serverTimestamp() })));
    await assertFails(setDoc(plan("owner"), names("viewer", { note: "x" })));
    await assertSucceeds(getDoc(plan("viewer")));
    await assertSucceeds(setDoc(plan("owner"), names("viewer")));
    await assertSucceeds(getDoc(plan("owner")));
    await assertSucceeds(getDoc(plan("viewer")));
    await assertFails(getDoc(plan("editor")));
    await assertFails(getDoc(plan("stranger")));
    await assertFails(deleteDoc(plan("viewer")));
    await assertSucceeds(deleteDoc(plan("owner")));
  });

  await run("the relative has to wait out the silence before asking", async () => {
    const ask = (uid, changes = {}) => updateDoc(plan(uid), { askedAt: serverTimestamp(), ...changes });
    await silent(364);
    await assertFails(ask("viewer"));
    await silent(366);
    await assertFails(ask("editor"));
    await assertFails(ask("viewer", { askedAt: inDays(-40) }));
    await assertFails(ask("viewer", { silenceDays: 180 }));
    await assertFails(ask("viewer", { lastSeenAt: inDays(-900) }));
    await assertSucceeds(ask("viewer"));
    await assertFails(takeOver("viewer"));
    await assertSucceeds(updateDoc(plan("viewer"), { askedAt: null }));
  });

  await run("the owner showing up ends the request", async () => {
    await silent(500, 31);
    await assertSucceeds(updateDoc(plan("owner"), { lastSeenAt: serverTimestamp(), askedAt: null }));
    await assertFails(takeOver("viewer"));
    await assertFails(updateDoc(plan("viewer"), { askedAt: serverTimestamp() }));
  });

  await run("after thirty more days the relative takes over, all or nothing", async () => {
    await silent(500, 29);
    await assertFails(takeOver("viewer"));
    await silent(500);
    await assertFails(takeOver("viewer"));
    await silent(20, 31);
    await assertFails(takeOver("viewer"));
    await silent(500, 31);
    await assertFails(takeOver("editor"));
    await assertFails(takeOver("viewer", { keepPlan: true }));
    await assertFails(takeOver("viewer", { dropOldOwner: true }));
    await assertFails(takeOver("viewer", { collaborator: { role: "viewer" } }));
    await assertFails(takeOver("viewer", { family: { collaboratorIds: ["viewer"] } }));
    await assertFails(takeOver("viewer", { family: { ownerId: "editor" } }));
    await assertSucceeds(takeOver("viewer"));
    await assertSucceeds(updateDoc(doc(db("viewer"), "families", familyId), {
      name: "Kept going", updatedAt: serverTimestamp(),
    }));
    // Whoever comes back is still in the family, and can get it back.
    await assertSucceeds(getDoc(doc(db("owner"), "families", familyId)));
    await assertFails(deleteDoc(doc(db("owner"), "families", familyId)));
    await assertSucceeds(handOver("viewer", "owner"));
  });

  await run("a relative who left gets nothing", async () => {
    await silent(500, 31);
    await assertSucceeds(leave("viewer"));
    await assertFails(getDoc(plan("viewer")));
    await assertFails(takeOver("viewer"));
  });

  await run("handing the archive over ends the plan", async () => {
    await silent(500, 31);
    const store = db("owner");
    const batch = writeBatch(store);
    batch.update(doc(store, "families", familyId), {
      ownerId: "editor", ownerName: "editor", updatedAt: serverTimestamp(),
    });
    batch.delete(doc(store, "families", familyId, "collaborators", "editor"));
    batch.set(doc(store, "families", familyId, "collaborators", "owner"), {
      userId: "owner", displayName: "Owner", role: "editor", status: "active", invitedBy: "owner",
      createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    });
    batch.delete(doc(store, "family_successions", familyId));
    await assertSucceeds(batch.commit());
    await assertFails(takeOver("viewer"));
  });

  // ---- Paid status --------------------------------------------------------
  await run("nobody can grant their own family a paid plan", async () => {
    for (const uid of ["owner", "editor"]) {
      await assertFails(
        updateDoc(doc(db(uid), "families", familyId), {
          plan: "family",
          updatedAt: serverTimestamp(),
        }),
      );
      await assertFails(
        setDoc(doc(db(uid), "family_entitlements", familyId), { plan: "family" }),
      );
    }
    await assertFails(
      setDoc(doc(db("fresh"), "families", "family-fresh"), {
        name: "Fresh",
        ownerId: "fresh",
        createdBy: "fresh",
        collaboratorIds: ["fresh"],
        plan: "family",
        createdAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      }),
    );
  });

  await run("a family sees its own paid plan and no other", async () => {
    await asServer((server) =>
      setDoc(doc(server, "family_entitlements", familyId), { plan: "family" }),
    );
    await assertSucceeds(getDoc(doc(db("viewer"), "family_entitlements", familyId)));
    await assertFails(getDoc(doc(db("stranger"), "family_entitlements", familyId)));
  });

  await run("only the owner removes a paid plan, along with the archive", async () => {
    await asServer((server) =>
      setDoc(doc(server, "family_entitlements", familyId), { plan: "family" }),
    );
    const plan = (uid) => doc(db(uid), "family_entitlements", familyId);
    await assertFails(updateDoc(plan("owner"), { expiresAt: inDays(999) }));
    await assertFails(deleteDoc(plan("editor")));
    await assertFails(deleteDoc(plan("stranger")));
    await assertSucceeds(deleteDoc(plan("owner")));
  });

  // ---- Handing in a purchase ----------------------------------------------
  const claim = (uid, overrides = {}) => ({
    familyId,
    payerId: uid,
    signedTransaction: "signed.by.apple",
    status: "pending",
    createdAt: serverTimestamp(),
    ...overrides,
  });
  const handIn = (uid, overrides) =>
    setDoc(doc(db(uid), "purchase_claims", `claim-${uid}`), claim(uid, overrides));

  await run("anyone in the family can pay, and nobody else", async () => {
    await assertSucceeds(handIn("owner"));
    await assertSucceeds(handIn("viewer"));
    await assertFails(handIn("stranger"));
    await assertFails(handIn("editor", { familyId: otherFamilyId }));
    await assertFails(handIn("editor", { payerId: "owner" }));
    await assertFails(
      setDoc(
        doc(testEnv.unauthenticatedContext().firestore(), "purchase_claims", "nobody"),
        claim("nobody"),
      ),
    );
  });

  await run("a purchase can't answer itself or carry anything else", async () => {
    await assertFails(handIn("owner", { status: "recorded" }));
    await assertFails(handIn("owner", { plan: "family" }));
    await assertFails(handIn("owner", { signedTransaction: 1 }));
    await assertFails(handIn("owner", { signedTransaction: "a".repeat(20001) }));
    await assertFails(handIn("owner", { createdAt: inDays(-1) }));
  });

  await run("only the payer sees the answer and clears it away", async () => {
    await assertSucceeds(handIn("editor"));
    const handedIn = (uid) => doc(db(uid), "purchase_claims", "claim-editor");
    await assertFails(updateDoc(handedIn("editor"), { status: "recorded" }));
    await assertFails(getDoc(handedIn("owner")));
    await assertFails(deleteDoc(handedIn("owner")));
    const own = (uid, payer) =>
      getDocs(query(collection(db(uid), "purchase_claims"), where("payerId", "==", payer)));
    await assertFails(own("owner", "editor"));
    await assertSucceeds(own("editor", "editor"));
    await assertSucceeds(getDoc(handedIn("editor")));
    await assertSucceeds(deleteDoc(handedIn("editor")));
  });

  await run("the server's subscription records are closed to everybody", async () => {
    const record = (uid) => doc(db(uid), "app_store_subscriptions", "1000");
    await assertFails(getDoc(record("owner")));
    await assertFails(setDoc(record("owner"), { familyId }));
  });

  await testEnv.cleanup();
  if (failures > 0) {
    console.error(`${failures} membership rules test(s) failed.`);
    process.exitCode = 1;
  } else {
    console.log("All membership rules tests passed.");
  }
}

main().catch(async (error) => {
  console.error(error);
  if (testEnv) await testEnv.cleanup();
  process.exitCode = 1;
});
