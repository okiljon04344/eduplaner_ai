// Firestore rules test for R002 owner (developer) access and restrictions.
// Run:
//   NODE_BIN="$(which node)" && firebase emulators:exec --only auth,firestore --project demo-rules \
//     "${NODE_BIN} tool/rules_check/owner_rules.mjs"
import assert from 'node:assert/strict';

const PROJECT = 'demo-rules';
const AUTH_BASE = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1';
const FS_BASE = `http://127.0.0.1:8085/v1/projects/${PROJECT}/databases/(default)/documents`;
const ADMIN_TOKEN = 'owner';

const jsonHeaders = (token) => ({
  'Content-Type': 'application/json',
  ...(token ? { Authorization: `Bearer ${token}` } : {}),
});

async function seedDoc(path, fields) {
  const res = await fetch(`${FS_BASE}/${path}`, {
    method: 'PATCH',
    headers: jsonHeaders(ADMIN_TOKEN),
    body: JSON.stringify({ fields }),
  });
  assert.equal(res.status, 200, `seed ${path} failed (${res.status}): ${await res.text()}`);
}

async function signInGoogle(sub, email, emailVerified = true) {
  const idTokenPayload = JSON.stringify({ sub, email, email_verified: emailVerified });
  const res = await fetch(`${AUTH_BASE}/accounts:signInWithIdp?key=x`, {
    method: 'POST',
    headers: jsonHeaders(),
    body: JSON.stringify({
      postBody: `id_token=${encodeURIComponent(idTokenPayload)}&providerId=google.com`,
      requestUri: 'http://localhost',
      returnIdpCredential: true,
      returnSecureToken: true,
    }),
  });
  const data = await res.json();
  assert.ok(data.idToken && data.localId, `signInGoogle failed: ${JSON.stringify(data)}`);
  return data;
}

async function setClaimsAndVerified(localId, customClaims, emailVerified) {
  const res = await fetch(`${AUTH_BASE}/accounts:update?key=x`, {
    method: 'POST',
    headers: jsonHeaders(ADMIN_TOKEN),
    body: JSON.stringify({
      localId,
      emailVerified,
      customAttributes: JSON.stringify(customClaims),
    }),
  });
  assert.equal(res.status, 200, `accounts:update failed (${res.status}): ${await res.text()}`);
}

async function signUpPassword(email) {
  const res = await fetch(`${AUTH_BASE}/accounts:signUp?key=x`, {
    method: 'POST',
    headers: jsonHeaders(),
    body: JSON.stringify({ email, password: 'test-pass-123', returnSecureToken: true }),
  });
  return res.json();
}

async function signInPassword(email) {
  const res = await fetch(`${AUTH_BASE}/accounts:signInWithPassword?key=x`, {
    method: 'POST',
    headers: jsonHeaders(),
    body: JSON.stringify({ email, password: 'test-pass-123', returnSecureToken: true }),
  });
  return res.json();
}

async function runQuery(token, structuredQuery) {
  return fetch(`${FS_BASE}:runQuery`, {
    method: 'POST',
    headers: jsonHeaders(token),
    body: JSON.stringify({ structuredQuery }),
  });
}

// ── Seed 2 schools and student data ────────────────────────────────────────
await seedDoc('schools/school-a.ed.jp', {
  name: { stringValue: 'School A' },
  admins: { arrayValue: { values: [{ stringValue: 'admin_a' }] } },
  teachers: { arrayValue: { values: [] } },
  courses: { arrayValue: { values: [{ stringValue: 'IT' }] } },
});
await seedDoc('schools/school-b.ed.jp', {
  name: { stringValue: 'School B' },
  admins: { arrayValue: { values: [{ stringValue: 'admin_b' }] } },
  teachers: { arrayValue: { values: [] } },
  courses: { arrayValue: { values: [{ stringValue: 'AI' }] } },
});
await seedDoc('school_days/school-b.ed.jp_1_AI_20260401', {
  domain: { stringValue: 'school-b.ed.jp' },
  date: { stringValue: '2026-04-01' },
});
await seedDoc('school_changes/school-b.ed.jp_1_AI', {
  items: { arrayValue: { values: [] } },
});
await seedDoc('school_overrides/school-b.ed.jp_1_AI_20260401', {
  domain: { stringValue: 'school-b.ed.jp' },
});
await seedDoc('school_admin/school-b.ed.jp', {
  testers: { arrayValue: { values: [] } },
});
await seedDoc('school_notices/notice_b1', {
  domain: { stringValue: 'school-b.ed.jp' },
  title: { stringValue: 'Hello B' },
});
await seedDoc('school_assignments/assign_b1', {
  domain: { stringValue: 'school-b.ed.jp' },
  title: { stringValue: 'HW B' },
});
await seedDoc('school_assignment_progress/assign_b1_stu_b', {
  domain: { stringValue: 'school-b.ed.jp' },
  sourceId: { stringValue: 'assign_b1' },
  uid: { stringValue: 'stu_b' },
});
await seedDoc('school_reads/school-b.ed.jp_n_notice_b1_stu_b', {
  domain: { stringValue: 'school-b.ed.jp' },
  target: { stringValue: 'n_notice_b1' },
  uid: { stringValue: 'stu_b' },
});
await seedDoc('users/stu_b', {
  name: { stringValue: 'Student B' },
  schoolDomain: { stringValue: 'school-b.ed.jp' },
});
await seedDoc('assignments/stu_b_personal', {
  userId: { stringValue: 'stu_b' },
  title: { stringValue: 'Personal HW' },
});
await seedDoc('owner_audit/audit_1', {
  uid: { stringValue: 'owner_uid' },
  action: { stringValue: 'owner_grant' },
  result: { stringValue: 'ok' },
});

const ts = Date.now();

// 1. Valid owner: Google provider + email_verified: true + custom claim owner: true
const validInit = await signInGoogle(`owner_sub_${ts}`, `owner${ts}@gmail.com`, true);
await setClaimsAndVerified(validInit.localId, { owner: true }, true);
const validOwner = await signInGoogle(`owner_sub_${ts}`, `owner${ts}@gmail.com`, true);

// 2. Spoofed owner (password provider, even with owner: true and email_verified: true)
const pwdEmail = `pwd_owner_${ts}@gmail.com`;
const pwdInit = await signUpPassword(pwdEmail);
await setClaimsAndVerified(pwdInit.localId, { owner: true }, true);
const pwdOwner = await signInPassword(pwdEmail);

// 3. Spoofed owner (Google provider, owner: true, email_verified: false)
const unvInit = await signInGoogle(`unv_sub_${ts}`, `unv${ts}@gmail.com`, false);
await setClaimsAndVerified(unvInit.localId, { owner: true }, false);
const unverifiedOwner = await signInGoogle(`unv_sub_${ts}`, `unv${ts}@gmail.com`, false);

// 4. Spoofed owner (Google provider, string claim owner: "true", email_verified: true)
const strInit = await signInGoogle(`str_sub_${ts}`, `str${ts}@gmail.com`, true);
await setClaimsAndVerified(strInit.localId, { owner: 'true' }, true);
const stringClaimOwner = await signInGoogle(`str_sub_${ts}`, `str${ts}@gmail.com`, true);

// 5. Normal verified student of school-a.ed.jp (no `owner` claim)
const stuInit = await signInGoogle(`stu_sub_${ts}`, `stu${ts}@school-a.ed.jp`, true);
await setClaimsAndVerified(stuInit.localId, {}, true);
const studentA = await signInGoogle(`stu_sub_${ts}`, `stu${ts}@school-a.ed.jp`, true);

// 6. Verified teacher of school-a.ed.jp (registered in schools.teachers, no `owner` claim)
const teacherEmail = `teacher${ts}@school-a.ed.jp`;
const teacherInit = await signInGoogle(`teacher_sub_${ts}`, teacherEmail, true);
await setClaimsAndVerified(teacherInit.localId, {}, true);
const teacherA = await signInGoogle(`teacher_sub_${ts}`, teacherEmail, true);

// 7. Verified school admin of school-a.ed.jp (registered in schools.admins, no `owner` claim)
const adminEmail = `admin${ts}@school-a.ed.jp`;
const adminInit = await signInGoogle(`admin_sub_${ts}`, adminEmail, true);
await setClaimsAndVerified(adminInit.localId, {}, true);
const adminA = await signInGoogle(`admin_sub_${ts}`, adminEmail, true);

// Seed school-a with real teacherA & adminA plus teacher-readable docs.
await seedDoc('schools/school-a.ed.jp', {
  name: { stringValue: 'School A' },
  admins: { arrayValue: { values: [{ stringValue: adminA.localId }] } },
  teachers: { arrayValue: { values: [{ stringValue: teacherEmail }] } },
  courses: { arrayValue: { values: [{ stringValue: 'IT' }] } },
});
await seedDoc('school_admin/school-a.ed.jp', {
  testers: { arrayValue: { values: [] } },
});
await seedDoc('school_assignment_progress/assign_a1_stu_a', {
  domain: { stringValue: 'school-a.ed.jp' },
  sourceId: { stringValue: 'assign_a1' },
  uid: { stringValue: studentA.localId },
});

async function writeSchoolRead(token, domain, target, uid) {
  const readId = `${domain}_${target}_${uid}`;
  return fetch(`${FS_BASE}:commit`, {
    method: 'POST',
    headers: jsonHeaders(token),
    body: JSON.stringify({
      writes: [
        {
          update: {
            name: `projects/${PROJECT}/databases/(default)/documents/school_reads/${readId}`,
            fields: {
              domain: { stringValue: domain },
              target: { stringValue: target },
              uid: { stringValue: uid },
            },
          },
          updateTransforms: [
            { fieldPath: 'at', setToServerValue: 'REQUEST_TIME' },
          ],
        },
      ],
    }),
  });
}

// ── Valid owner ALLOWED reads ──────────────────────────────────────────────
assert.equal(
  (await fetch(`${FS_BASE}/schools`, { headers: { Authorization: `Bearer ${validOwner.idToken}` } })).status,
  200,
  'valid owner must be able to list schools',
);
for (const path of [
  'schools/school-a.ed.jp',
  'schools/school-b.ed.jp',
  'school_days/school-b.ed.jp_1_AI_20260401',
  'school_changes/school-b.ed.jp_1_AI',
  'school_overrides/school-b.ed.jp_1_AI_20260401',
  'school_admin/school-b.ed.jp',
  'school_notices/notice_b1',
  'school_assignments/assign_b1',
]) {
  const res = await fetch(`${FS_BASE}/${path}`, {
    headers: { Authorization: `Bearer ${validOwner.idToken}` },
  });
  assert.equal(res.status, 200, `valid owner GET ${path} must be allowed`);
}

for (const col of ['school_assignment_progress', 'school_reads']) {
  const res = await runQuery(validOwner.idToken, {
    from: [{ collectionId: col }],
    where: {
      fieldFilter: {
        field: { fieldPath: 'domain' },
        op: 'EQUAL',
        value: { stringValue: 'school-b.ed.jp' },
      },
    },
  });
  assert.equal(res.status, 200, `valid owner LIST ${col} must be allowed`);
}

// ── Valid owner DENIED operations ──────────────────────────────────────────
// Cannot set schoolDomain on own user profile (must never enrol as a student).
const enrolAttempt = await fetch(`${FS_BASE}/users/${validOwner.localId}`, {
  method: 'PATCH',
  headers: jsonHeaders(validOwner.idToken),
  body: JSON.stringify({
    fields: {
      name: { stringValue: 'Owner' },
      schoolDomain: { stringValue: 'school-b.ed.jp' },
    },
  }),
});
assert.equal(enrolAttempt.status, 403, 'owner must NOT be able to set schoolDomain');

// Can still save own profile when schoolDomain is null.
const cleanProfile = await fetch(`${FS_BASE}/users/${validOwner.localId}`, {
  method: 'PATCH',
  headers: jsonHeaders(validOwner.idToken),
  body: JSON.stringify({
    fields: {
      name: { stringValue: 'Owner' },
      schoolDomain: { nullValue: null },
    },
  }),
});
assert.equal(cleanProfile.status, 200, 'owner may save own profile with schoolDomain: null');

// Cannot write school_reads (even with valid server timestamp payload).
const readReceiptAttempt = await writeSchoolRead(
  validOwner.idToken,
  'school-b.ed.jp',
  'n_notice_b1',
  validOwner.localId,
);
assert.equal(readReceiptAttempt.status, 403, 'owner must NOT write school_reads');

// Cannot read other students' personal data.
for (const path of ['users/stu_b', 'assignments/stu_b_personal']) {
  const res = await fetch(`${FS_BASE}/${path}`, {
    headers: { Authorization: `Bearer ${validOwner.idToken}` },
  });
  assert.equal(res.status, 403, `owner must NOT read ${path}`);
}

// Nobody (valid owner, normal user, unauth) can read or write owner_audit.
for (const [label, token] of [
  ['unauth', null],
  ['studentA', studentA.idToken],
  ['validOwner', validOwner.idToken],
]) {
  assert.equal(
    (await fetch(`${FS_BASE}/owner_audit/audit_1`, {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    })).status,
    403,
    `${label} GET owner_audit must be denied`,
  );
  assert.equal(
    (await fetch(`${FS_BASE}/owner_audit/audit_new`, {
      method: 'PATCH',
      headers: jsonHeaders(token),
      body: JSON.stringify({ fields: { action: { stringValue: 'forged' } } }),
    })).status,
    403,
    `${label} PATCH owner_audit must be denied`,
  );
}

// ── Non-owners and spoofed owners DENIED cross-school access & school list ─
for (const [label, token] of [
  ['password-provider owner', pwdOwner.idToken],
  ['unverified owner', unverifiedOwner.idToken],
  ['string-claim owner', stringClaimOwner.idToken],
  ['normal studentA', studentA.idToken],
  ['unauth', null],
]) {
  const headers = token ? { Authorization: `Bearer ${token}` } : {};
  assert.equal(
    (await fetch(`${FS_BASE}/schools`, { headers })).status,
    403,
    `${label} LIST schools must be denied`,
  );
  for (const path of [
    'schools/school-b.ed.jp',
    'school_days/school-b.ed.jp_1_AI_20260401',
    'school_admin/school-b.ed.jp',
    'school_notices/notice_b1',
    'school_assignments/assign_b1',
  ]) {
    assert.equal(
      (await fetch(`${FS_BASE}/${path}`, { headers })).status,
      403,
      `${label} GET ${path} must be denied`,
    );
  }
}

// ── Regression tests: regular student / teacher / school admin (no `owner` claim) ─
// 1. Normal verified student can read their own school.
assert.equal(
  (await fetch(`${FS_BASE}/schools/school-a.ed.jp`, {
    headers: { Authorization: `Bearer ${studentA.idToken}` },
  })).status,
  200,
  'studentA must still be able to read their own school',
);

// 2. Normal verified student (without `owner` claim) can save their own schoolDomain.
const studentEnrol = await fetch(`${FS_BASE}/users/${studentA.localId}`, {
  method: 'PATCH',
  headers: jsonHeaders(studentA.idToken),
  body: JSON.stringify({
    fields: {
      name: { stringValue: 'Student A' },
      schoolDomain: { stringValue: 'school-a.ed.jp' },
    },
  }),
});
assert.equal(
  studentEnrol.status,
  200,
  'verified student without owner claim must be able to save own schoolDomain',
);

// 3. Normal verified student (without `owner` claim) can write their own school_reads.
const studentRead = await writeSchoolRead(
  studentA.idToken,
  'school-a.ed.jp',
  'n_notice_a1',
  studentA.localId,
);
assert.equal(
  studentRead.status,
  200,
  'verified student without owner claim must be able to write own school_reads',
);

// 4. Registered teacher & school admin (without `owner` claim) can perform isSchoolTeacher operations.
for (const [label, token] of [
  ['teacherA', teacherA.idToken],
  ['adminA', adminA.idToken],
]) {
  for (const col of ['school_reads', 'school_assignment_progress']) {
    const res = await runQuery(token, {
      from: [{ collectionId: col }],
      where: {
        fieldFilter: {
          field: { fieldPath: 'domain' },
          op: 'EQUAL',
          value: { stringValue: 'school-a.ed.jp' },
        },
      },
    });
    assert.equal(res.status, 200, `${label} must be able to LIST ${col} for own school`);
  }
}
assert.equal(
  (await fetch(`${FS_BASE}/school_admin/school-a.ed.jp`, {
    headers: { Authorization: `Bearer ${adminA.idToken}` },
  })).status,
  200,
  'adminA must be able to GET school_admin for own school',
);

console.log('owner rules check ok');
