import { test } from 'node:test';
import assert from 'node:assert/strict';
import { detachFromSchool, loadSchool } from '../school/staff.js';

/** Minimal in-memory Firestore: doc get/set and transactions. */
function fakeDb(seed = {}) {
  const store = new Map(Object.entries(seed));
  const ref = (path) => ({
    path,
    get: async () => ({ exists: store.has(path), data: () => store.get(path) }),
    set: async (data) => { store.set(path, data); },
  });
  return {
    store,
    collection: (col) => ({ doc: (id) => ref(`${col}/${id}`) }),
    runTransaction: async (fn) => fn({
      get: (r) => r.get(),
      set: (r, data) => { store.set(r.path, data); },
      update: (r, data) => { store.set(r.path, { ...store.get(r.path), ...data }); },
    }),
  };
}

const LEGACY = {
  name: 'Tokyo School', courses: ['A'], policy: { schemaVersion: 1 },
  admins: ['adm'], teachers: ['t@tokyo.ac.jp'],
  teacherProfiles: { 't@tokyo.ac.jp': { name: '大谷' } }, file: { id: 'f1' },
};

test('detachFromSchool clears only a matching schoolDomain', async () => {
  const db = fakeDb({
    'users/t1': { name: 'T', schoolDomain: 'tokyo.ac.jp', grade: '1', course: 'A' },
    'users/t2': { name: 'U', schoolDomain: 'other.ac.jp' },
  });
  assert.equal(await detachFromSchool(db, 't1', 'tokyo.ac.jp'), true);
  assert.deepEqual(db.store.get('users/t1'), { name: 'T', schoolDomain: null, grade: '1', course: 'A' });
  assert.equal(await detachFromSchool(db, 't2', 'tokyo.ac.jp'), false);
  assert.equal(db.store.get('users/t2').schoolDomain, 'other.ac.jp');
  assert.equal(await detachFromSchool(db, 'missing', 'tokyo.ac.jp'), false);
});

test('loadSchool returns null for a missing school or an empty domain', async () => {
  assert.equal(await loadSchool(fakeDb(), 'tokyo.ac.jp'), null);
  assert.equal(await loadSchool(fakeDb(), ''), null);
});

test('loadSchool moves legacy staff fields out of the student-readable doc', async () => {
  const db = fakeDb({ 'schools/tokyo.ac.jp': LEGACY });
  assert.deepEqual(await loadSchool(db, 'tokyo.ac.jp'), LEGACY);
  assert.deepEqual(db.store.get('schools/tokyo.ac.jp'),
    { name: 'Tokyo School', courses: ['A'], policy: { schemaVersion: 1 } });
  assert.deepEqual(db.store.get('school_staff/tokyo.ac.jp'), {
    admins: ['adm'], teachers: ['t@tokyo.ac.jp'],
    teacherProfiles: { 't@tokyo.ac.jp': { name: '大谷' } }, file: { id: 'f1' },
  });
  // Second read: same view, now from the two docs.
  assert.deepEqual(await loadSchool(db, 'tokyo.ac.jp'), LEGACY);
});

test('loadSchool moves legacy tester emails to the admin-only doc', async () => {
  const db = fakeDb({
    'schools/tokyo.ac.jp': { name: 'Tokyo School', admins: ['adm'], testers: ['a@gmail.com', 'b@gmail.com'] },
    'school_admin/tokyo.ac.jp': { testers: ['b@gmail.com', 'c@gmail.com'] },
  });
  await loadSchool(db, 'tokyo.ac.jp');
  assert.deepEqual(db.store.get('schools/tokyo.ac.jp'), { name: 'Tokyo School' });
  assert.deepEqual(db.store.get('school_admin/tokyo.ac.jp').testers.sort(), ['a@gmail.com', 'b@gmail.com', 'c@gmail.com']);
});

test('loadSchool keeps what the staff doc already holds over a legacy leftover', async () => {
  const db = fakeDb({
    'schools/tokyo.ac.jp': { name: 'Tokyo School', admins: ['old'] },
    'school_staff/tokyo.ac.jp': { admins: ['new'] },
  });
  assert.deepEqual((await loadSchool(db, 'tokyo.ac.jp')).admins, ['new']);
  assert.deepEqual(db.store.get('school_staff/tokyo.ac.jp'), { admins: ['new'] });
  assert.deepEqual(db.store.get('schools/tokyo.ac.jp'), { name: 'Tokyo School' });
});
