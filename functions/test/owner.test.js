import { test } from 'node:test';
import assert from 'node:assert/strict';
import { getFirestore } from 'firebase-admin/firestore';
import { getAuth } from 'firebase-admin/auth';
import {
  GET_USERS_BATCH_SIZE,
  OWNER_REAUTH_MAX_AGE_SEC,
  REAUTH_REQUIRED_MESSAGE,
  filterOutOwnerUsers,
  hasOwnerClaimAttempt,
  isOwnerAccountByEmail,
  normalizeSchoolDomain,
  parseOwnerEmails,
  recordOwnerAudit,
  verifyOwnerAccess,
} from '../school/owner.js';
import { publishAssignment } from '../school/assignments.js';
import { notifyClass } from '../school/sync.js';
import { classSizes } from '../school/class_sizes.js';
import { setSchoolStudentEdit, setSchoolTester } from '../index.js';

function makeFakeDb() {
  const docs = new Map();
  let autoId = 0;

  const makeSnap = (path, id) => {
    const data = docs.get(path);
    return {
      exists: data !== undefined,
      id,
      ref: { path, id },
      data: () => (data ? structuredClone(data) : undefined),
    };
  };

  const makeQuery = (col, filters = []) => ({
    where: (field, op, val) => makeQuery(col, [...filters, [field, op, val]]),
    get: async () => {
      const matched = [];
      for (const [path, data] of docs.entries()) {
        if (!path.startsWith(`${col}/`)) continue;
        const ok = filters.every(([f, op, v]) => op === '==' && data[f] === v);
        if (ok) {
          const id = path.slice(col.length + 1);
          matched.push(makeSnap(path, id));
        }
      }
      return { docs: matched, empty: matched.length === 0, size: matched.length };
    },
  });

  const db = {
    docs,
    seed(path, data) {
      docs.set(path, structuredClone(data));
    },
    audits() {
      return [...docs.entries()]
        .filter(([p]) => p.startsWith('owner_audit/'))
        .map(([, d]) => d);
    },
    collection(col) {
      return {
        ...makeQuery(col),
        doc(id) {
          const docId = id ?? `auto_${++autoId}`;
          const path = `${col}/${docId}`;
          return {
            id: docId,
            path,
            get: async () => makeSnap(path, docId),
            set: async (data, opts) => {
              if (opts?.merge && docs.has(path)) {
                docs.set(path, { ...docs.get(path), ...structuredClone(data) });
              } else {
                docs.set(path, structuredClone(data));
              }
            },
            delete: async () => {
              docs.delete(path);
            },
          };
        },
      };
    },
    batch() {
      const ops = [];
      return {
        set: (ref, data, opts) => ops.push(() => {
          if (opts?.merge && docs.has(ref.path)) {
            docs.set(ref.path, { ...docs.get(ref.path), ...structuredClone(data) });
          } else {
            docs.set(ref.path, structuredClone(data));
          }
        }),
        delete: (ref) => ops.push(() => docs.delete(ref.path)),
        commit: async () => {
          for (const fn of ops) fn();
        },
      };
    },
  };
  return db;
}

function makeFakeAuth(records = {}) {
  const getUsersCalls = [];
  return {
    getUsersCalls,
    async getUser(uid) {
      if (!records[uid]) {
        const err = new Error('not found');
        err.code = 'auth/user-not-found';
        throw err;
      }
      return records[uid];
    },
    async getUserByEmail(email) {
      const found = Object.values(records).find(
        (u) => String(u.email ?? '').toLowerCase() === String(email).toLowerCase(),
      );
      if (!found) {
        const err = new Error('not found');
        err.code = 'auth/user-not-found';
        throw err;
      }
      return found;
    },
    async getUsers(identifiers) {
      getUsersCalls.push(identifiers);
      const users = [];
      for (const id of identifiers) {
        if (records[id.uid]) users.push(records[id.uid]);
      }
      return { users, notFound: [] };
    },
  };
}

const NOW = new Date('2026-08-20T05:00:00Z');
const NOW_SEC = Math.floor(NOW.getTime() / 1000);

function validOwnerRequest(overrides = {}) {
  return {
    auth: {
      uid: 'owner_uid',
      token: {
        owner: true,
        email: 'owner@gmail.com',
        email_verified: true,
        auth_time: NOW_SEC - 60,
        firebase: { sign_in_provider: 'google.com' },
        ...(overrides.token ?? {}),
      },
    },
    app: 'app' in overrides ? overrides.app : { appId: 'app-1' },
    data: { domain: 'ihit.ac.jp', ...(overrides.data ?? {}) },
  };
}

function validOwnerRecord(overrides = {}) {
  return {
    uid: 'owner_uid',
    email: 'owner@gmail.com',
    disabled: false,
    customClaims: { owner: true },
    tokensValidAfterTime: new Date((NOW_SEC - 3600) * 1000).toUTCString(),
    ...overrides,
  };
}

test('parseOwnerEmails, hasOwnerClaimAttempt, and normalizeSchoolDomain', () => {
  assert.deepEqual(
    parseOwnerEmails(' Owner@Gmail.com , other@gmail.com, owner@gmail.com , '),
    ['owner@gmail.com', 'other@gmail.com'],
  );
  assert.deepEqual(parseOwnerEmails(''), []);

  assert.equal(hasOwnerClaimAttempt({ owner: true }), true);
  assert.equal(hasOwnerClaimAttempt({ owner: 'true' }), true);
  assert.equal(hasOwnerClaimAttempt({ owner: 1 }), true);
  assert.equal(hasOwnerClaimAttempt({ owner: false }), false);
  assert.equal(hasOwnerClaimAttempt({ owner: null }), false);
  assert.equal(hasOwnerClaimAttempt({}), false);

  assert.equal(normalizeSchoolDomain('IHIT.ac.jp '), 'ihit.ac.jp');
  assert.equal(normalizeSchoolDomain('a/b.jp'), '');
  assert.equal(normalizeSchoolDomain('..bad'), '');
  assert.equal(normalizeSchoolDomain('localhost'), '');
  assert.equal(normalizeSchoolDomain(null), '');
});

test('verifyOwnerAccess succeeds when all multi-factor, revocation, App Check, and domain checks pass', async () => {
  const db = makeFakeDb();
  db.seed('schools/ihit.ac.jp', { name: 'IHIT', grades: [1, 2], courses: ['IT'] });
  const auth = makeFakeAuth({ owner_uid: validOwnerRecord() });

  const res = await verifyOwnerAccess({
    request: validOwnerRequest(),
    ownerEmails: ['owner@gmail.com'],
    action: 'deleteSchoolNotice',
    targetId: 'n1',
    requireRecentAuth: true,
    enforceAppCheck: true,
    auth,
    db,
    now: () => NOW,
    auditNow: () => NOW,
  });

  assert.equal(res.domain, 'ihit.ac.jp');
  assert.equal(res.school.name, 'IHIT');
  assert.equal(db.audits().length, 0);
});

test('verifyOwnerAccess denies spoofed claim, unverified email, non-Google provider, and non-allowlisted email and logs audit without PII', async () => {
  const cases = [
    {
      name: 'string owner claim',
      req: validOwnerRequest({ token: { owner: 'true' } }),
      code: 'permission-denied',
      reason: 'invalid-owner-claim',
    },
    {
      name: 'unverified email',
      req: validOwnerRequest({ token: { email_verified: false } }),
      code: 'permission-denied',
      reason: 'email-unverified',
    },
    {
      name: 'password provider instead of google.com',
      req: validOwnerRequest({ token: { firebase: { sign_in_provider: 'password' } } }),
      code: 'permission-denied',
      reason: 'non-google-provider',
    },
    {
      name: 'email not in OWNER_EMAILS',
      req: validOwnerRequest({ token: { email: 'attacker@gmail.com' } }),
      code: 'permission-denied',
      reason: 'not-in-owner-emails',
    },
    {
      name: 'missing App Check',
      req: validOwnerRequest({ app: undefined }),
      code: 'failed-precondition',
      reason: 'app-check-missing',
    },
    {
      name: 'invalid domain format',
      req: validOwnerRequest({ data: { domain: '../etc' } }),
      code: 'invalid-argument',
      reason: 'invalid-domain',
    },
    {
      name: 'nonexistent school domain',
      req: validOwnerRequest({ data: { domain: 'missing.ed.jp' } }),
      code: 'not-found',
      reason: 'school-not-found',
    },
  ];

  for (const c of cases) {
    const db = makeFakeDb();
    db.seed('schools/ihit.ac.jp', { name: 'IHIT' });
    const auth = makeFakeAuth({ owner_uid: validOwnerRecord() });

    await assert.rejects(
      () => verifyOwnerAccess({
        request: c.req,
        ownerEmails: ['owner@gmail.com'],
        action: 'setSchoolTeacher',
        targetId: 'add',
        requireRecentAuth: true,
        enforceAppCheck: true,
        auth,
        db,
        now: () => NOW,
        auditNow: () => NOW,
      }),
      { code: c.code },
      c.name,
    );

    const audits = db.audits();
    assert.equal(audits.length, 1, `${c.name} should write 1 audit entry`);
    assert.equal(audits[0].uid, 'owner_uid');
    assert.equal(audits[0].result, 'denied');
    assert.equal(audits[0].reason, c.reason);
    // Ensure no email or token is ever stored in owner_audit.
    const serialized = JSON.stringify(audits[0]);
    assert.ok(!serialized.includes('@'), `${c.name}: audit must not contain email`);
    assert.ok(!('token' in audits[0]), `${c.name}: audit must not contain token`);
  }
});

test('verifyOwnerAccess enforces immediate revocation via tokensValidAfterTime, removed claim, and disabled user', async () => {
  const db = makeFakeDb();
  db.seed('schools/ihit.ac.jp', { name: 'IHIT' });

  // 1. tokensValidAfterTime is newer than token.auth_time
  const revokedAuth = makeFakeAuth({
    owner_uid: validOwnerRecord({
      tokensValidAfterTime: new Date((NOW_SEC - 30) * 1000).toUTCString(),
    }),
  });
  await assert.rejects(
    () => verifyOwnerAccess({
      request: validOwnerRequest({ token: { auth_time: NOW_SEC - 60 } }),
      ownerEmails: ['owner@gmail.com'],
      action: 'deleteSchoolNotice',
      auth: revokedAuth,
      db,
      now: () => NOW,
      auditNow: () => NOW,
    }),
    { code: 'unauthenticated' },
  );
  assert.equal(db.audits().at(-1).reason, 'token-revoked');

  // 2. Live customClaims no longer has owner: true
  const claimRemovedAuth = makeFakeAuth({
    owner_uid: validOwnerRecord({ customClaims: {} }),
  });
  await assert.rejects(
    () => verifyOwnerAccess({
      request: validOwnerRequest(),
      ownerEmails: ['owner@gmail.com'],
      action: 'deleteSchoolNotice',
      auth: claimRemovedAuth,
      db,
      now: () => NOW,
      auditNow: () => NOW,
    }),
    { code: 'permission-denied' },
  );
  assert.equal(db.audits().at(-1).reason, 'owner-claim-revoked');

  // 3. Disabled user record
  const disabledAuth = makeFakeAuth({
    owner_uid: validOwnerRecord({ disabled: true }),
  });
  await assert.rejects(
    () => verifyOwnerAccess({
      request: validOwnerRequest(),
      ownerEmails: ['owner@gmail.com'],
      action: 'deleteSchoolNotice',
      auth: disabledAuth,
      db,
      now: () => NOW,
      auditNow: () => NOW,
    }),
    { code: 'permission-denied' },
  );
  assert.equal(db.audits().at(-1).reason, 'owner-claim-revoked');
});

test('verifyOwnerAccess enforces recent login (<= 1 hour) only for dangerous operations', async () => {
  const db = makeFakeDb();
  db.seed('schools/ihit.ac.jp', { name: 'IHIT' });
  const auth = makeFakeAuth({
    owner_uid: validOwnerRecord({
      tokensValidAfterTime: new Date((NOW_SEC - 10000) * 1000).toUTCString(),
    }),
  });

  const staleReq = validOwnerRequest({
    token: { auth_time: NOW_SEC - OWNER_REAUTH_MAX_AGE_SEC - 5 },
  });

  // Dangerous operation -> rejected with REAUTH_REQUIRED
  await assert.rejects(
    () => verifyOwnerAccess({
      request: staleReq,
      ownerEmails: ['owner@gmail.com'],
      action: 'deleteSchoolAssignment',
      requireRecentAuth: true,
      auth,
      db,
      now: () => NOW,
      auditNow: () => NOW,
    }),
    { code: 'failed-precondition', message: REAUTH_REQUIRED_MESSAGE },
  );
  assert.equal(db.audits().at(-1).reason, 'reauth-required');

  // Non-dangerous operation -> allowed
  const ok = await verifyOwnerAccess({
    request: staleReq,
    ownerEmails: ['owner@gmail.com'],
    action: 'publishSchoolNotice',
    requireRecentAuth: false,
    auth,
    db,
    now: () => NOW,
    auditNow: () => NOW,
  });
  assert.equal(ok.domain, 'ihit.ac.jp');
});

test('verifyOwnerAccess allows missing App Check only when enforceAppCheck is false (school-link.html)', async () => {
  const db = makeFakeDb();
  db.seed('schools/ihit.ac.jp', { name: 'IHIT' });
  const auth = makeFakeAuth({ owner_uid: validOwnerRecord() });

  const res = await verifyOwnerAccess({
    request: validOwnerRequest({ app: undefined }),
    ownerEmails: ['owner@gmail.com'],
    action: 'linkSchoolFile',
    enforceAppCheck: false,
    auth,
    db,
    now: () => NOW,
  });
  assert.equal(res.domain, 'ihit.ac.jp');
});

test('recordOwnerAudit writes ok entries with no email or token', async () => {
  const db = makeFakeDb();
  await recordOwnerAudit(db, {
    uid: 'owner_uid',
    domain: 'ihit.ac.jp',
    action: 'publishSchoolNotice',
    targetId: 'notice_1',
    result: 'ok',
    now: () => NOW,
  });
  const [entry] = db.audits();
  assert.equal(entry.uid, 'owner_uid');
  assert.equal(entry.domain, 'ihit.ac.jp');
  assert.equal(entry.action, 'publishSchoolNotice');
  assert.equal(entry.targetId, 'notice_1');
  assert.equal(entry.result, 'ok');
  assert.equal(entry.at.getTime(), NOW.getTime());
});

test('filterOutOwnerUsers chunks getUsers into batches of 100 and excludes owner UIDs', async () => {
  assert.equal(GET_USERS_BATCH_SIZE, 100);
  const docs = [];
  const records = {};
  for (let i = 0; i < 250; i++) {
    const uid = `u_${i}`;
    docs.push({ id: uid, data: () => ({ name: `User ${i}` }) });
    records[uid] = {
      uid,
      customClaims: (i === 0 || i === 249) ? { owner: true } : {},
    };
  }
  const auth = makeFakeAuth(records);

  const filtered = await filterOutOwnerUsers(docs, { auth });

  assert.equal(auth.getUsersCalls.length, 3);
  assert.deepEqual(auth.getUsersCalls.map((b) => b.length), [100, 100, 50]);
  assert.equal(filtered.length, 248);
  assert.ok(!filtered.some((d) => d.id === 'u_0' || d.id === 'u_249'));
});

test('owner accounts are excluded from publishAssignment, notifyClass, and classSizes', async () => {
  const db = makeFakeDb();
  const domain = 'ihit.ac.jp';
  db.seed('users/student_1', {
    schoolDomain: domain,
    grade: '1',
    course: 'IT',
    name: 'Taro',
    fcmToken: 'tok_student_1',
    language: 'ja',
  });
  db.seed('users/student_2', {
    schoolDomain: domain,
    grade: '1',
    course: 'IT',
    name: 'Hanako',
    fcmToken: 'tok_student_2',
    language: 'ja',
  });
  db.seed('users/owner_uid', {
    schoolDomain: domain,
    grade: '1',
    course: 'IT',
    name: 'Owner',
    fcmToken: 'tok_owner',
    language: 'ja',
  });

  const auth = makeFakeAuth({
    student_1: { uid: 'student_1', customClaims: {} },
    student_2: { uid: 'student_2', customClaims: {} },
    owner_uid: { uid: 'owner_uid', customClaims: { owner: true } },
  });

  // 1. classSizes excludes owner
  const sizes = await classSizes(domain, { grades: [1], courses: ['IT'] }, { db, auth });
  assert.deepEqual(sizes, { '1_IT': 2 });

  // 2. notifyClass excludes owner token
  const sentTokens = [];
  const pushed = await notifyClass(
    domain,
    1,
    'IT',
    { title: 't', body: 'b' },
    {
      db,
      auth,
      sendMulticast: async (m) => {
        sentTokens.push(...m.tokens);
      },
    },
  );
  assert.equal(pushed, 2);
  assert.deepEqual(sentTokens.sort(), ['tok_student_1', 'tok_student_2']);

  // 3. publishAssignment excludes owner from copies & progress docs
  const res = await publishAssignment(
    domain,
    { grade: 1, course: 'IT', subject: 'Math', title: 'HW1', description: '', dueAt: new Date(NOW.getTime() + 86400000) },
    { uid: 'teacher_uid', name: 'Sensei' },
    {
      db,
      auth,
      now: () => NOW,
      notifyClass: async () => 2,
    },
  );
  assert.equal(res.students, 2);
  assert.ok(db.docs.has(`assignments/${res.id}_student_1`));
  assert.ok(db.docs.has(`assignments/${res.id}_student_2`));
  assert.ok(!db.docs.has(`assignments/${res.id}_owner_uid`));
  assert.ok(!db.docs.has(`school_assignment_progress/${res.id}_owner_uid`));
});

test('filterOutOwnerUsers fails open when auth.getUsers throws so notifyClass, publishAssignment, and classSizes still succeed', async () => {
  const db = makeFakeDb();
  const domain = 'ihit.ac.jp';
  db.seed('users/student_1', {
    schoolDomain: domain,
    grade: '1',
    course: 'IT',
    name: 'Taro',
    fcmToken: 'tok_student_1',
    language: 'ja',
  });
  db.seed('users/student_2', {
    schoolDomain: domain,
    grade: '1',
    course: 'IT',
    name: 'Hanako',
    fcmToken: 'tok_student_2',
    language: 'ja',
  });

  const failingAuth = {
    async getUsers() {
      const err = new Error('quota exceeded');
      err.code = 'auth/quota-exceeded';
      throw err;
    },
  };

  // 1. notifyClass continues sending notifications
  const sentTokens = [];
  const pushed = await notifyClass(
    domain,
    1,
    'IT',
    { title: 't', body: 'b' },
    {
      db,
      auth: failingAuth,
      sendMulticast: async (m) => {
        sentTokens.push(...m.tokens);
      },
    },
  );
  assert.equal(pushed, 2);
  assert.deepEqual(sentTokens.sort(), ['tok_student_1', 'tok_student_2']);

  // 2. publishAssignment still distributes assignments to students
  const res = await publishAssignment(
    domain,
    { grade: 1, course: 'IT', subject: 'Math', title: 'HW2', description: '', dueAt: new Date(NOW.getTime() + 86400000) },
    { uid: 'teacher_uid', name: 'Sensei' },
    {
      db,
      auth: failingAuth,
      now: () => NOW,
      notifyClass: async () => 2,
    },
  );
  assert.equal(res.students, 2);
  assert.ok(db.docs.has(`assignments/${res.id}_student_1`));
  assert.ok(db.docs.has(`assignments/${res.id}_student_2`));

  // 3. classSizes still returns counts
  const sizes = await classSizes(domain, { grades: [1], courses: ['IT'] }, { db, auth: failingAuth });
  assert.deepEqual(sizes, { '1_IT': 2 });
});

test('isOwnerAccountByEmail detects owners and handles missing users', async () => {
  const auth = makeFakeAuth({
    owner_uid: { uid: 'owner_uid', email: 'owner@gmail.com', customClaims: { owner: true } },
    normal_uid: { uid: 'normal_uid', email: 'user@gmail.com', customClaims: {} },
  });
  assert.equal(await isOwnerAccountByEmail(auth, 'owner@gmail.com'), true);
  assert.equal(await isOwnerAccountByEmail(auth, 'user@gmail.com'), false);
  assert.equal(await isOwnerAccountByEmail(auth, 'missing@gmail.com'), false);
});

test('non-owner request.data.domain is ignored and owner cannot be added as tester', async () => {
  const fs = getFirestore();
  const adminAuth = getAuth();
  const origCollection = fs.collection;
  const origBatch = fs.batch;
  const origGetUserByEmail = adminAuth.getUserByEmail;

  const fakeDb = makeFakeDb();
  fakeDb.seed('schools/school-a.ed.jp', {
    name: 'School A',
    allowStudentEdit: false,
  });
  fakeDb.seed('school_staff/school-a.ed.jp', { admins: ['admin_a'] });
  fakeDb.seed('schools/school-b.ed.jp', {
    name: 'School B',
    allowStudentEdit: false,
  });
  fakeDb.seed('school_staff/school-b.ed.jp', { admins: ['admin_b'] });

  fs.collection = fakeDb.collection.bind(fakeDb);
  fs.batch = fakeDb.batch.bind(fakeDb);
  adminAuth.getUserByEmail = async (email) => {
    if (email === 'owner@gmail.com') {
      return { uid: 'owner_uid', email, customClaims: { owner: true } };
    }
    const err = new Error('not found');
    err.code = 'auth/user-not-found';
    throw err;
  };

  try {
    // 1. Admin of school-a passes domain: 'school-b.ed.jp' -> ignored; only school-a updates.
    await setSchoolStudentEdit.run({
      auth: {
        uid: 'admin_a',
        token: { email: 'admin@school-a.ed.jp', email_verified: true },
      },
      data: { domain: 'school-b.ed.jp', allow: true },
    });
    assert.equal(fakeDb.docs.get('schools/school-a.ed.jp').allowStudentEdit, true);
    assert.equal(fakeDb.docs.get('schools/school-b.ed.jp').allowStudentEdit, false);

    // 2. Non-owner Gmail user trying to pass domain: 'school-a.ed.jp' -> permission-denied.
    await assert.rejects(
      () => setSchoolStudentEdit.run({
        auth: {
          uid: 'random_gmail',
          token: { email: 'random@gmail.com', email_verified: true },
        },
        data: { domain: 'school-a.ed.jp', allow: false },
      }),
      { code: 'permission-denied' },
    );

    // 3. Adding an owner account as a tester is rejected.
    await assert.rejects(
      () => setSchoolTester.run({
        auth: {
          uid: 'admin_a',
          token: { email: 'admin@school-a.ed.jp', email_verified: true },
        },
        data: { email: 'owner@gmail.com', add: true },
      }),
      { code: 'invalid-argument' },
    );
  } finally {
    fs.collection = origCollection;
    fs.batch = origBatch;
    adminAuth.getUserByEmail = origGetUserByEmail;
  }
});
