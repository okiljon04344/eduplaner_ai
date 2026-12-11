import { before, test } from 'node:test';
import assert from 'node:assert/strict';

const PROJECT_ID = process.env.GCLOUD_PROJECT || 'eduplannerai-97365';
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8085';
const BASE_URL = `http://${EMULATOR_HOST}/v1/projects/${PROJECT_ID}/databases/(default)/documents`;
const CLEAR_URL = `http://${EMULATOR_HOST}/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`;

function unsignedJwt({ uid, email, emailVerified = true }) {
  const header = Buffer.from(JSON.stringify({ alg: 'none', typ: 'JWT' })).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  const payload = Buffer.from(
    JSON.stringify({
      iss: `https://securetoken.google.com/${PROJECT_ID}`,
      aud: PROJECT_ID,
      auth_time: now,
      user_id: uid,
      sub: uid,
      iat: now,
      exp: now + 3600,
      email,
      email_verified: emailVerified,
      firebase: {
        identities: { email: [email] },
        sign_in_provider: 'google.com',
      },
    }),
  ).toString('base64url');
  return `${header}.${payload}.`;
}

async function fsRequest(method, docPath, { token, body } = {}) {
  const url = `${BASE_URL}/${docPath}`;
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  const res = await fetch(url, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, json: await res.json().catch(() => ({})) };
}

async function seedDoc(docPath, fields) {
  const res = await fsRequest('PATCH', docPath, {
    token: 'owner',
    body: { fields },
  });
  assert.equal(res.status, 200, `Seed failed for ${docPath}: ${JSON.stringify(res.json)}`);
}

const studentToken = unsignedJwt({ uid: 'stu_uid', email: 'student@tokyo.ac.jp' });
const teacherToken = unsignedJwt({ uid: 'tch_uid', email: 'teacher@tokyo.ac.jp' });
const adminToken = unsignedJwt({ uid: 'adm_uid', email: 'admin@tokyo.ac.jp' });
const outsiderToken = unsignedJwt({ uid: 'out_uid', email: 'outsider@gmail.com' });

const policyPatchBody = {
  fields: {
    policy: {
      mapValue: {
        fields: {
          schemaVersion: { integerValue: '1' },
        },
      },
    },
  },
};

const domainBody = { fields: { domain: { stringValue: 'tokyo.ac.jp' } } };

before(async () => {
  const cleared = await fetch(CLEAR_URL, { method: 'DELETE' });
  assert.equal(cleared.status, 200, 'Firestore emulator must be running on FIRESTORE_EMULATOR_HOST');

  await seedDoc('schools/tokyo.ac.jp', {
    name: { stringValue: 'Tokyo School' },
    admins: { arrayValue: { values: [{ stringValue: 'adm_uid' }] } },
    teachers: { arrayValue: { values: [{ stringValue: 'teacher@tokyo.ac.jp' }] } },
    policy: {
      mapValue: {
        fields: {
          schemaVersion: { integerValue: '1' },
          revision: { integerValue: '1' },
        },
      },
    },
  });
  await seedDoc('school_policy_history/h1', { domain: { stringValue: 'tokyo.ac.jp' } });
  await seedDoc('timetable_import_drafts/d1', { domain: { stringValue: 'tokyo.ac.jp' } });
  await seedDoc('timetable_import_history/ih1', { domain: { stringValue: 'tokyo.ac.jp' } });
});

// --- schools/{domain} ---
test('schools/{domain}: domain student can get school doc', async () => {
  const res = await fsRequest('GET', 'schools/tokyo.ac.jp', { token: studentToken });
  assert.equal(res.status, 200);
});

test('schools/{domain}: outsider cannot get school doc', async () => {
  const res = await fsRequest('GET', 'schools/tokyo.ac.jp', { token: outsiderToken });
  assert.equal(res.status, 403);
});

test('schools/{domain}.policy: student client write denied', async () => {
  const res = await fsRequest('PATCH', 'schools/tokyo.ac.jp?updateMask.fieldPaths=policy', {
    token: studentToken,
    body: policyPatchBody,
  });
  assert.equal(res.status, 403);
});

test('schools/{domain}.policy: teacher client write denied', async () => {
  const res = await fsRequest('PATCH', 'schools/tokyo.ac.jp?updateMask.fieldPaths=policy', {
    token: teacherToken,
    body: policyPatchBody,
  });
  assert.equal(res.status, 403);
});

test('schools/{domain}.policy: admin client direct write denied', async () => {
  const res = await fsRequest('PATCH', 'schools/tokyo.ac.jp?updateMask.fieldPaths=policy', {
    token: adminToken,
    body: policyPatchBody,
  });
  assert.equal(res.status, 403);
});

// --- school_policy_history ---
test('school_policy_history: client reads denied (student, teacher, admin)', async () => {
  for (const token of [studentToken, teacherToken, adminToken]) {
    const res = await fsRequest('GET', 'school_policy_history/h1', { token });
    assert.equal(res.status, 403);
  }
});

test('school_policy_history: client writes denied (student, teacher, admin)', async () => {
  for (const token of [studentToken, teacherToken, adminToken]) {
    const res = await fsRequest('PATCH', 'school_policy_history/h1', { token, body: domainBody });
    assert.equal(res.status, 403);
  }
});

// --- timetable_import_drafts ---
test('timetable_import_drafts: client reads denied (student, teacher, admin)', async () => {
  for (const token of [studentToken, teacherToken, adminToken]) {
    const res = await fsRequest('GET', 'timetable_import_drafts/d1', { token });
    assert.equal(res.status, 403);
  }
});

test('timetable_import_drafts: client writes denied (student, teacher, admin)', async () => {
  for (const token of [studentToken, teacherToken, adminToken]) {
    const res = await fsRequest('PATCH', 'timetable_import_drafts/d1', { token, body: domainBody });
    assert.equal(res.status, 403);
  }
});

// --- timetable_import_history ---
test('timetable_import_history: client reads denied (student, teacher, admin)', async () => {
  for (const token of [studentToken, teacherToken, adminToken]) {
    const res = await fsRequest('GET', 'timetable_import_history/ih1', { token });
    assert.equal(res.status, 403);
  }
});

test('timetable_import_history: client writes denied (student, teacher, admin)', async () => {
  for (const token of [studentToken, teacherToken, adminToken]) {
    const res = await fsRequest('PATCH', 'timetable_import_history/ih1', { token, body: domainBody });
    assert.equal(res.status, 403);
  }
});

// --- Client-writable collections: class lock, push cooldown, key allowlists ---
const enc = (v) => {
  if (v === null) return { nullValue: null };
  if (v instanceof Date) return { timestampValue: v.toISOString() };
  if (Array.isArray(v)) return { arrayValue: { values: v.map(enc) } };
  if (typeof v === 'number') return Number.isInteger(v) ? { integerValue: String(v) } : { doubleValue: v };
  if (typeof v === 'boolean') return { booleanValue: v };
  return { stringValue: String(v) };
};
const fieldsOf = (obj) => Object.fromEntries(Object.entries(obj).map(([k, v]) => [k, enc(v)]));
const seed = (path, obj) => seedDoc(path, fieldsOf(obj));
/** Writes only [keys] of [obj] (a key missing from [obj] is deleted); no keys = whole document. */
const write = (path, token, obj, keys) => fsRequest(
  'PATCH',
  path + (keys ? `?${keys.map((k) => `updateMask.fieldPaths=${k}`).join('&')}` : ''),
  { token, body: { fields: fieldsOf(obj) } },
);
const tokenOf = (uid) => unsignedJwt({ uid, email: `${uid}@tokyo.ac.jp` });
const NOW = new Date('2026-12-01T00:00:00Z');
const BIG = 'x'.repeat(5000);

// What the app itself writes (UserModel / ClassModel / AssignmentModel / MessageModel .toFirestore()).
const userDoc = {
  name: 'Sato', email: 'lock1@tokyo.ac.jp', photoUrl: null, classId: null, school: 'Tokyo School',
  schoolType: 'vocational', grade: '1', program: null, faculty: null, department: null, course: 'A',
  schoolDomain: 'tokyo.ac.jp', createdAt: NOW,
};
const classDoc = (uid) => ({
  userId: uid, subject: 'Math', teacher: 'Tanaka', room: '101', dayOfWeek: '月', period: 2,
  colorHex: '#4F46E5', createdAt: NOW, groupId: null, status: 'normal', statusNote: null, statusDate: null,
});
const assignmentDoc = (uid) => ({
  userId: uid, title: 'Report', subject: 'Math', description: null, dueDate: NOW, status: 'notStarted',
  difficulty: 1, progress: 0, createdAt: NOW, aiCompletionPercent: null, aiMissingParts: [], aiAdvice: null,
  aiAnalyzedAt: null,
});

test('class lock: a locked student cannot delete and recreate the profile', async () => {
  await seedDoc('schools/tokyo.ac.jp?updateMask.fieldPaths=courses', fieldsOf({ courses: ['A', 'B'] }));
  await seed('users/lock1', userDoc);
  assert.equal((await fsRequest('DELETE', 'users/lock1', { token: tokenOf('lock1') })).status, 403);
});

test('class lock: a locked student cannot drop schoolDomain to unlock', async () => {
  await seed('users/lock2', userDoc);
  const t = tokenOf('lock2');
  assert.equal((await write('users/lock2', t, { schoolDomain: null }, ['schoolDomain'])).status, 403);
  assert.equal((await write('users/lock2', t, {}, ['schoolDomain'])).status, 403);
  assert.equal((await write('users/lock2', t, { course: 'B' }, ['course'])).status, 403);
  assert.equal((await write('users/lock2', t, { name: 'Sato Hana' }, ['name'])).status, 200);
});

test('class lock: an unlinked user still edits class and deletes freely', async () => {
  await seed('users/free1', { ...userDoc, schoolDomain: null });
  const t = tokenOf('free1');
  assert.equal((await write('users/free1', t, { course: 'B' }, ['course'])).status, 200);
  assert.equal((await fsRequest('DELETE', 'users/free1', { token: t })).status, 200);
});

test('class lock: a removed test account can clear its stale schoolDomain', async () => {
  await seed('users/out_uid', { ...userDoc, email: 'outsider@gmail.com' });
  assert.equal((await write('users/out_uid', outsiderToken, { schoolDomain: null, course: null },
    ['schoolDomain', 'course'])).status, 200);
});

test('users: app payloads pass, unknown or oversized fields do not', async () => {
  const t = tokenOf('new1');
  assert.equal((await write('users/new1', t, { ...userDoc, schoolDomain: null })).status, 200);
  assert.equal((await write('users/new1', t, { fcmToken: 'tok', language: 'ja' }, ['fcmToken', 'language'])).status, 200);
  assert.equal((await write('users/new1', t, { aiFileConsentAt: NOW, aiFileConsentVersion: 1 },
    ['aiFileConsentAt', 'aiFileConsentVersion'])).status, 200);
  assert.equal((await write('users/new1', t, { junk: BIG }, ['junk'])).status, 403);
  assert.equal((await write('users/new1', t, { program: BIG }, ['program'])).status, 403);
  assert.equal((await write('users/new2', tokenOf('new2'), { ...userDoc, schoolDomain: null, junk: 'x' })).status, 403);
});

test('timetables: owner cannot touch the push cooldown or add unknown fields', async () => {
  const t = tokenOf('own1');
  assert.equal((await write('timetables/c_new', t, classDoc('own1'))).status, 200);
  assert.equal((await write('timetables/c_new', t, { ...classDoc('own1'), subject: 'Physics' },
    Object.keys(classDoc('own1')))).status, 200);
  assert.equal((await write('timetables/c_junk', t, { ...classDoc('own1'), junk: BIG })).status, 403);
  assert.equal((await write('timetables/c_pre', t, { ...classDoc('own1'), statusPushSentAt: new Date(0) })).status, 403);

  await seed('timetables/c_sent', { ...classDoc('own1'), statusPushSentAt: NOW });
  assert.equal((await write('timetables/c_sent', t, { statusPushSentAt: new Date(0) }, ['statusPushSentAt'])).status, 403);
  assert.equal((await write('timetables/c_sent', t, {}, ['statusPushSentAt'])).status, 403);
  assert.equal((await write('timetables/c_sent', t, { junk: BIG }, ['junk'])).status, 403);
  assert.equal((await write('timetables/c_sent', t, { period: [BIG] }, ['period'])).status, 403);
  assert.equal((await write('timetables/c_sent', t, { dayOfWeek: BIG }, ['dayOfWeek'])).status, 403);
  assert.equal((await write('timetables/c_sent', t, { dayOfWeek: '火' }, ['dayOfWeek'])).status, 200);
  assert.equal((await write('timetables/c_sent', t, { status: 'cancelled', statusNote: 'sick', statusDate: NOW,
    statusReportedBy: 'own1' }, ['status', 'statusNote', 'statusDate', 'statusReportedBy'])).status, 200);
});

test('assignments: app payloads pass, unknown or oversized fields do not', async () => {
  const t = tokenOf('own2');
  assert.equal((await write('assignments/a_new', t, assignmentDoc('own2'))).status, 200);
  assert.equal((await write('assignments/a_new', t, { status: 'done', progress: 100 }, ['status', 'progress'])).status, 200);
  assert.equal((await write('assignments/a_new', t, { aiCompletionPercent: 80, aiMissingParts: ['intro', 'summary'],
    aiAdvice: 'ok', aiAnalyzedAt: NOW }, ['aiCompletionPercent', 'aiMissingParts', 'aiAdvice', 'aiAnalyzedAt'])).status, 200);
  assert.equal((await write('assignments/a_new', t, { aiMissingParts: [BIG] }, ['aiMissingParts'])).status, 403);
  assert.equal((await write('assignments/a_new', t, { junk: BIG }, ['junk'])).status, 403);
  assert.equal((await write('assignments/a_junk', t, { ...assignmentDoc('own2'), junk: 'x' })).status, 403);

  // A distributed copy keeps working for the student (server-set source* stay untouched).
  await seed('assignments/a_src', { ...assignmentDoc('own2'), sourceId: 's1', sourceDomain: 'tokyo.ac.jp', sourceTeacher: 'T' });
  assert.equal((await write('assignments/a_src', t, { status: 'done', progress: 100 }, ['status', 'progress'])).status, 200);
});

test('ai_chats messages: app payload passes, unknown fields do not', async () => {
  const t = tokenOf('own3');
  const msg = { content: 'hello', role: 'user', timestamp: NOW, botId: 'planner' };
  assert.equal((await write('ai_chats/own3/messages/m1', t, msg)).status, 200);
  assert.equal((await write('ai_chats/own3/messages/m2', t, { ...msg, junk: BIG })).status, 403);
  assert.equal((await write('ai_chats/own3/messages/m3', t, { ...msg, role: BIG })).status, 403);
});

// --- school_staff: teacher emails, profiles, admin uids, Drive file link ---
const staffDoc = {
  admins: { arrayValue: { values: [{ stringValue: 'adm_uid' }] } },
  teachers: { arrayValue: { values: [{ stringValue: 'teacher@tokyo.ac.jp' }] } },
};
const getAs = (path, token) => fsRequest('GET', path, { token }).then((r) => r.status);

test('school staff: a school not migrated yet still resolves roles from schools/{domain}', async () => {
  await seedDoc('school_admin/tokyo.ac.jp', { testers: { arrayValue: { values: [] } } });
  assert.equal(await getAs('school_admin/tokyo.ac.jp', adminToken), 200);
  assert.equal(await getAs('school_admin/tokyo.ac.jp', teacherToken), 403);
});

test('school staff: after the split only teachers and admins read school_staff', async () => {
  await seedDoc('school_staff/tokyo.ac.jp', staffDoc);
  // What loadSchool leaves behind: no staff fields in the student-readable doc.
  await seedDoc('schools/tokyo.ac.jp?updateMask.fieldPaths=admins&updateMask.fieldPaths=teachers', {});

  assert.equal(await getAs('school_staff/tokyo.ac.jp', adminToken), 200);
  assert.equal(await getAs('school_staff/tokyo.ac.jp', teacherToken), 200);
  assert.equal(await getAs('school_staff/tokyo.ac.jp', studentToken), 403);
  assert.equal(await getAs('school_staff/tokyo.ac.jp', outsiderToken), 403);
  assert.equal(await getAs('school_admin/tokyo.ac.jp', adminToken), 200);
  assert.equal(await getAs('school_admin/tokyo.ac.jp', studentToken), 403);

  const school = await fsRequest('GET', 'schools/tokyo.ac.jp', { token: studentToken });
  assert.equal(school.status, 200);
  assert.deepEqual(Object.keys(school.json.fields).sort(), ['courses', 'name', 'policy']);

  for (const token of [studentToken, teacherToken, adminToken]) {
    assert.equal((await fsRequest('PATCH', 'school_staff/tokyo.ac.jp', { token, body: { fields: staffDoc } })).status, 403);
  }
});

// --- Pilot test accounts (setSchoolTester) keep working as students of the school ---
test('test account: a Gmail tester reads the school, enrols, and is denied staff data', async () => {
  const tester = unsignedJwt({ uid: 'tester_uid', email: 'tester@gmail.com' });
  await seedDoc('school_testers/tester@gmail.com', { domain: { stringValue: 'tokyo.ac.jp' } });
  assert.equal(await getAs('schools/tokyo.ac.jp', tester), 200);
  assert.equal(await getAs('school_testers/tester@gmail.com', tester), 200);
  assert.equal((await write('users/tester_uid', tester,
    { ...userDoc, email: 'tester@gmail.com', schoolDomain: 'tokyo.ac.jp' })).status, 200);
  assert.equal(await getAs('school_staff/tokyo.ac.jp', tester), 403);
  assert.equal(await getAs('schools/tokyo.ac.jp', outsiderToken), 403);
});

test('email case and verification: mixed-case school email works, unverified tester reads nothing', async () => {
  const mixed = unsignedJwt({ uid: 'mix_uid', email: 'Student2@Tokyo.AC.jp' });
  assert.equal(await getAs('schools/tokyo.ac.jp', mixed), 200);
  const mixedTester = unsignedJwt({ uid: 'tester_uid', email: 'Tester@Gmail.com' });
  assert.equal(await getAs('schools/tokyo.ac.jp', mixedTester), 200);
  const unverified = unsignedJwt({ uid: 'fake_uid', email: 'tester@gmail.com', emailVerified: false });
  assert.equal(await getAs('school_testers/tester@gmail.com', unverified), 403);
  assert.equal(await getAs('schools/tokyo.ac.jp', unverified), 403);
});

test('study_groups and ai_reports: only the app payload is accepted', async () => {
  const t = tokenOf('own4');
  const group = { name: 'G', code: 'ABCDEF', ownerId: 'own4', memberIds: ['own4'], createdAt: NOW };
  assert.equal((await write('study_groups/g_ok', t, group)).status, 200);
  assert.equal((await write('study_groups/g_junk', t, { ...group, junk: BIG })).status, 403);
  // Leaving may only touch membership: not createdAt, not new fields.
  await seed('study_groups/g_two', { ...group, memberIds: ['own4', 'mate'] });
  assert.equal((await write('study_groups/g_two', t, { memberIds: ['mate'], junk: BIG }, ['memberIds', 'junk'])).status, 403);
  assert.equal((await write('study_groups/g_two', t, { memberIds: ['mate'], createdAt: new Date(0) }, ['memberIds', 'createdAt'])).status, 403);
  assert.equal((await write('study_groups/g_two', t, { memberIds: ['mate'], ownerId: 'mate' }, ['memberIds', 'ownerId'])).status, 200);
  const report = { userId: 'own4', kind: 'chat', botId: 'planner', refId: 'm1', excerpt: 'x', createdAt: NOW };
  assert.equal((await write('ai_reports/r_backdated', t, report)).status, 403);
  // What the app sends: createdAt as a server timestamp (FieldValue.serverTimestamp()).
  const { createdAt, ...rest } = report;
  const name = `projects/${PROJECT_ID}/databases/(default)/documents/ai_reports/r_ok`;
  const res = await fetch(`${BASE_URL}:commit`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${t}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ writes: [{
      update: { name, fields: fieldsOf(rest) },
      currentDocument: { exists: false },
      updateTransforms: [{ fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME' }],
    }] }),
  });
  assert.equal(res.status, 200, JSON.stringify(await res.json().catch(() => ({}))));
  assert.ok(createdAt);
});
