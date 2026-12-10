// Grant or revoke the app owner (developer) custom claim (`owner: true`).
//
// Default: DRY-RUN — shows all planned changes without modifying anything.
// Pass `--apply` to execute changes.
//
// Usage (from functions/ directory):
//   node scripts/set_owner.mjs --email <email> --grant              (dry-run)
//   node scripts/set_owner.mjs --email <email> --grant --apply      (apply grant)
//   node scripts/set_owner.mjs --email <email> --revoke             (dry-run)
//   node scripts/set_owner.mjs --email <email> --revoke --apply     (apply revoke)
//
// Security notes:
//   - Never prints email addresses, tokens, or raw custom-claim payloads.
//   - Also remember to keep the Cloud Functions `OWNER_EMAILS` parameter in sync.

import { initializeApp, applicationDefault } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';

const PROJECT_ID = 'eduplannerai-97365';

const argv = process.argv.slice(2);
const emailIdx = argv.indexOf('--email');
const email = emailIdx >= 0 ? String(argv[emailIdx + 1] ?? '').trim().toLowerCase() : '';
const grant = argv.includes('--grant');
const revoke = argv.includes('--revoke');
const apply = argv.includes('--apply');

if (!email || !email.includes('@') || grant === revoke) {
  console.error('Usage: node scripts/set_owner.mjs --email <email> (--grant | --revoke) [--apply]');
  process.exit(1);
}

initializeApp({ credential: applicationDefault(), projectId: PROJECT_ID });
const auth = getAuth();
const db = getFirestore();

try {
  const user = await auth.getUserByEmail(email);
  const existingClaims = { ...(user.customClaims ?? {}) };
  const currentlyOwner = existingClaims.owner === true;
  const hasGoogleProvider = (user.providerData ?? []).some((p) => p.providerId === 'google.com');

  const userRef = db.collection('users').doc(user.uid);
  const testerRef = db.collection('school_testers').doc(email);
  const [userSnap, testerSnap] = await Promise.all([userRef.get(), testerRef.get()]);

  const currentSchoolDomain = userSnap.exists ? (userSnap.data()?.schoolDomain ?? null) : null;
  const hasTesterDoc = testerSnap.exists;
  const testerDomain = hasTesterDoc ? (testerSnap.data()?.domain ?? null) : null;

  const action = grant ? 'owner_grant' : 'owner_revoke';
  console.log(`\nAction          : ${grant ? 'GRANT owner' : 'REVOKE owner'} ${apply ? '(APPLY)' : '(DRY-RUN)'}`);
  console.log(`uid             : ${user.uid}`);
  console.log(`emailVerified   : ${user.emailVerified ? 'yes' : 'NO (owner access requires verified email)'}`);
  console.log(`googleProvider  : ${hasGoogleProvider ? 'yes' : 'NO (owner access requires Google sign-in)'}`);
  console.log(`disabled        : ${user.disabled ? 'yes' : 'no'}`);
  console.log(`current owner   : ${currentlyOwner ? 'yes' : 'no'}`);
  console.log('Planned changes :');
  if (grant) {
    console.log(`  - custom claim owner: ${currentlyOwner ? 'true (already set)' : 'false/unset -> true'}`);
    console.log(
      `  - users/${user.uid}.schoolDomain: ${currentSchoolDomain ? `${currentSchoolDomain} -> null` : 'already null/absent'}`,
    );
    console.log(
      `  - school_testers entry: ${hasTesterDoc ? `DELETE (was mapped to ${testerDomain})` : 'none'}`,
    );
  } else {
    console.log(`  - custom claim owner: ${currentlyOwner ? 'true -> removed' : 'already unset'}`);
    console.log('  - revokeRefreshTokens(uid): YES (invalidates existing sessions immediately on Cloud Functions)');
  }
  console.log(`  - owner_audit: record { uid: "${user.uid}", action: "${action}", result: "ok" }\n`);

  if (!apply) {
    console.log('DRY-RUN complete. No changes were written. Re-run with --apply to execute.\n');
    process.exit(0);
  }

  if (grant) {
    const nextClaims = { ...existingClaims, owner: true };
    await auth.setCustomUserClaims(user.uid, nextClaims);

    const writes = [];
    if (userSnap.exists && currentSchoolDomain != null) {
      writes.push(userRef.set({ schoolDomain: null }, { merge: true }));
    }
    if (hasTesterDoc) {
      writes.push(testerRef.delete());
      if (testerDomain) {
        const adminRef = db.collection('school_admin').doc(testerDomain);
        writes.push(adminRef.set({ testers: FieldValue.arrayRemove(email) }, { merge: true }));
      }
    }
    writes.push(
      db.collection('owner_audit').doc().set({
        uid: user.uid,
        domain: null,
        action,
        targetId: user.uid,
        result: 'ok',
        at: FieldValue.serverTimestamp(),
      }),
    );
    await Promise.all(writes);
    console.log('Applied: owner claim granted and audit log recorded.');
    console.log('Note: Ensure OWNER_EMAILS in Cloud Functions parameters includes this account.\n');
  } else {
    const nextClaims = { ...existingClaims };
    delete nextClaims.owner;
    await auth.setCustomUserClaims(user.uid, nextClaims);
    await auth.revokeRefreshTokens(user.uid);
    await db.collection('owner_audit').doc().set({
      uid: user.uid,
      domain: null,
      action,
      targetId: user.uid,
      result: 'ok',
      at: FieldValue.serverTimestamp(),
    });
    console.log('Applied: owner claim removed, refresh tokens revoked, and audit log recorded.\n');
  }
} catch (err) {
  const safeMsg = String(err?.message ?? err).replaceAll(email, '[redacted]');
  console.error('Error:', err?.code ?? '', safeMsg);
  process.exit(1);
}
