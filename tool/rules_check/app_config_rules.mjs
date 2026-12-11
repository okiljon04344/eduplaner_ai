// Firestore rules test for app_config/{platform}.
// Run:
//   firebase emulators:exec --only auth,firestore --project demo-rules \
//     "$(which node) tool/rules_check/app_config_rules.mjs"
import assert from 'node:assert/strict';

const PROJECT = 'demo-rules';
const AUTH_BASE = 'http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1';
const FS_BASE = `http://127.0.0.1:8085/v1/projects/${PROJECT}/databases/(default)/documents`;

const jsonHeaders = (token) => ({
  'Content-Type': 'application/json',
  ...(token ? { Authorization: `Bearer ${token}` } : {}),
});

async function signUp(email) {
  const res = await fetch(`${AUTH_BASE}/accounts:signUp?key=x`, {
    method: 'POST',
    headers: jsonHeaders(),
    body: JSON.stringify({ email, password: 'test-pass-123', returnSecureToken: true }),
  });
  return res.json();
}

// Admin-bypass token ("owner" is the emulator's built-in admin token for seeding).
const ADMIN_TOKEN = 'owner';

const docBody = {
  fields: {
    latestBuild: { integerValue: '2' },
    minBuild: { integerValue: '1' },
    downloadUrl: { stringValue: 'https://appdistribution.firebase.dev/i/sample' },
    notes: { stringValue: 'bug fix' },
  },
};

// Seed android, web, and a disallowed doc id via emulator admin token.
for (const id of ['android', 'web', 'secret']) {
  const seed = await fetch(`${FS_BASE}/app_config/${id}`, {
    method: 'PATCH',
    headers: jsonHeaders(ADMIN_TOKEN),
    body: JSON.stringify(docBody),
  });
  assert.equal(seed.status, 200, `seed app_config/${id} should succeed`);
}

const user = await signUp(`u${Date.now()}@example.test`);
assert.ok(user.idToken, 'user signup should return idToken');

// 1. Anyone (unauthenticated & authenticated) can read app_config/android and app_config/web.
for (const id of ['android', 'web']) {
  const unauthGet = await fetch(`${FS_BASE}/app_config/${id}`);
  assert.equal(unauthGet.status, 200, `unauth GET app_config/${id} must be allowed`);

  const authGet = await fetch(`${FS_BASE}/app_config/${id}`, {
    headers: { Authorization: `Bearer ${user.idToken}` },
  });
  assert.equal(authGet.status, 200, `auth GET app_config/${id} must be allowed`);
}

// 2. Disallowed document IDs are denied for both unauthenticated and authenticated users.
for (const id of ['secret', 'ios', 'other']) {
  const unauthDenied = await fetch(`${FS_BASE}/app_config/${id}`);
  assert.equal(unauthDenied.status, 403, `unauth GET app_config/${id} must be denied`);

  const authDenied = await fetch(`${FS_BASE}/app_config/${id}`, {
    headers: { Authorization: `Bearer ${user.idToken}` },
  });
  assert.equal(authDenied.status, 403, `auth GET app_config/${id} must be denied`);
}

// 3. Collection list on app_config is denied for both unauthenticated and authenticated users.
assert.equal((await fetch(`${FS_BASE}/app_config`)).status, 403, 'unauth LIST app_config must be denied');
assert.equal(
  (await fetch(`${FS_BASE}/app_config`, { headers: { Authorization: `Bearer ${user.idToken}` } })).status,
  403,
  'auth LIST app_config must be denied',
);

// 4. Nobody (unauthenticated or authenticated) can create, update, or delete app_config.
for (const id of ['android', 'web', 'ios']) {
  for (const token of [null, user.idToken]) {
    const patchRes = await fetch(`${FS_BASE}/app_config/${id}`, {
      method: 'PATCH',
      headers: jsonHeaders(token),
      body: JSON.stringify(docBody),
    });
    assert.equal(patchRes.status, 403, `PATCH app_config/${id} (auth=${Boolean(token)}) must be denied`);

    const delRes = await fetch(`${FS_BASE}/app_config/${id}`, {
      method: 'DELETE',
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    assert.equal(delRes.status, 403, `DELETE app_config/${id} (auth=${Boolean(token)}) must be denied`);
  }
}

console.log('app_config rules check ok');
