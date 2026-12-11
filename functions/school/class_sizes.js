import { filterOutOwnerUsers } from './owner.js';

/**
 * Class sizes (headcount) aggregation for the school teacher overview.
 *
 * Counts enrolled students for every (grade, course) combination. When an
 * Auth instance is supplied, owner accounts are excluded via batched
 * `auth.getUsers` lookups; otherwise falls back to Firestore's count() query.
 * UZ: Maktab o'qituvchisi umumiy ko'rinishi uchun sinf o'lchamlari (o'quvchilar soni) agregatsiyasi.
 */

/**
 * Builds the canonical lookup key for a class: `<grade>_<course>`.
 * UZ: Sinf uchun kanonik qidiruv kalitini yaratadi: `<grade>_<course>`.
 */
export function classKey(grade, course) {
  return `${grade}_${course}`;
}

/**
 * Returns a map of class keys to enrolled student counts for every
 * grade x course combination in the school.
 *
 * @param {string} domain School email domain
 * @param {object} school School doc data containing `grades` and `courses`
 * @param {{ db: object, auth?: object }} deps Firestore database and optional Auth instance
 * @returns {Promise<Record<string, number>>} e.g. { "1_農業": 22, "1_観光": 0 }
 * UZ: Maktabdagi har bir grade x course kombinatsiyasi uchun sinf kalitlaridan ro'yxatdan o'tgan
 * o'quvchilar soniga bo'lgan map'ni qaytaradi.
 */
export async function classSizes(domain, school, { db, auth } = {}) {
  const grades = Array.isArray(school?.grades) ? school.grades : [];
  const courses = Array.isArray(school?.courses) ? school.courses : [];

  const pairs = [];
  for (const grade of grades) {
    for (const course of courses) {
      pairs.push({ grade, course });
    }
  }

  if (pairs.length === 0) return {};

  if (auth) {
    const query = db.collection('users').where('schoolDomain', '==', domain);
    if (typeof query.get === 'function') {
      const snap = await query.get();
      const nonOwners = await filterOutOwnerUsers(snap.docs, { auth });
      const counts = Object.fromEntries(pairs.map(({ grade, course }) => [classKey(grade, course), 0]));
      for (const doc of nonOwners) {
        const data = doc.data() ?? {};
        const key = classKey(data.grade, data.course);
        if (Object.prototype.hasOwnProperty.call(counts, key)) {
          counts[key] += 1;
        }
      }
      return counts;
    }
  }

  const results = await Promise.all(
    pairs.map(async ({ grade, course }) => {
      const snap = await db.collection('users')
        .where('schoolDomain', '==', domain)
        .where('grade', '==', String(grade))
        .where('course', '==', course)
        .count()
        .get();
      return [classKey(grade, course), snap.data()?.count ?? 0];
    })
  );

  return Object.fromEntries(results);
}
