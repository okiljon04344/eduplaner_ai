/**
 * The staff-only half of a school.
 *
 * `schools/{domain}` is readable by every student of the school, so it must
 * hold nothing personal. Teacher emails and profiles, admin uids and the
 * Drive file link live in `school_staff/{domain}`, which firestore.rules
 * opens only to that school's teachers and admins.
 *
 * UZ: Maktabning faqat xodimlar uchun yarmi.
 *
 * `schools/{domain}` ni maktabning har bir talabasi o'qiy oladi, shuning uchun unda shaxsiy
 * hech narsa bo'lmasligi kerak. O'qituvchi emaillari va profillari, admin uid'lari hamda Drive
 * fayl havolasi `school_staff/{domain}` da turadi; firestore.rules uni faqat shu maktabning
 * o'qituvchi va adminlariga ochadi.
 */
export const STAFF_FIELDS = ['admins', 'teachers', 'teacherProfiles', 'file'];

export const staffRef = (db, domain) => db.collection('school_staff').doc(domain);

// Pilot tester emails also sat in the school doc once; they belong in the
// admin-only school_admin/{domain}.
// UZ: Pilot tester emaillari ham bir vaqtlar maktab hujjatida turgan; ularning joyi
// faqat admin o'qiydigan school_admin/{domain}.
const hasLegacy = (school) => [...STAFF_FIELDS, 'testers'].some((k) => k in school);

/**
 * Moves the staff fields a school doc still carries from before the split
 * into `school_staff/{domain}`. Fields already in the staff doc win.
 *
 * UZ: Maktab hujjatida ajratishdan oldingi davrdan qolgan xodim maydonlarini
 * `school_staff/{domain}` ga ko'chiradi. Xodimlar hujjatida allaqachon bor maydonlar ustun.
 */
async function migrateStaff(db, domain) {
  const schoolRef = db.collection('schools').doc(domain);
  await db.runTransaction(async (tx) => {
    const school = (await tx.get(schoolRef)).data() ?? {};
    if (!hasLegacy(school)) return;
    const staff = (await tx.get(staffRef(db, domain))).data() ?? {};
    const adminRef = db.collection('school_admin').doc(domain);
    const admin = 'testers' in school ? (await tx.get(adminRef)).data() ?? {} : null;
    const legacy = {};
    const rest = {};
    for (const [k, v] of Object.entries(school)) {
      if (k === 'testers') continue;
      (STAFF_FIELDS.includes(k) ? legacy : rest)[k] = v;
    }
    tx.set(staffRef(db, domain), { ...legacy, ...staff });
    if (admin) {
      tx.set(adminRef, { ...admin, testers: [...new Set([...(school.testers ?? []), ...(admin.testers ?? [])])] });
    }
    tx.set(schoolRef, rest);
  });
}

/**
 * The school as the server sees it: `schools/{domain}` with its staff half
 * merged in, or null when the school does not exist. Every server read of
 * admins / teachers / teacherProfiles / file goes through here, so the first
 * call after the split migrates the school.
 *
 * UZ: Maktab server ko'radigan ko'rinishda: `schools/{domain}` va unga qo'shilgan xodimlar
 * yarmi, yoki maktab mavjud bo'lmasa null. Serverning admins / teachers / teacherProfiles /
 * file bo'yicha har bir o'qishi shu yerdan o'tadi, shuning uchun ajratishdan keyingi birinchi
 * chaqiruv maktabni ko'chiradi.
 */
/**
 * Clears `users/{uid}.schoolDomain` when it is still [domain]. A removed test
 * account otherwise keeps its class: pushes and distributed assignments select
 * students by that field. Returns whether it changed anything.
 *
 * UZ: `users/{uid}.schoolDomain` hali [domain] bo'lsa, uni tozalaydi. Aks holda olib
 * tashlangan test hisobi o'z sinfida qolib ketadi: push'lar va tarqatilgan topshiriqlar
 * talabalarni shu maydon bo'yicha tanlaydi. Biror narsa o'zgardimi, shuni qaytaradi.
 */
export async function detachFromSchool(db, uid, domain) {
  const ref = db.collection('users').doc(uid);
  return db.runTransaction(async (tx) => {
    if ((await tx.get(ref)).data()?.schoolDomain !== domain) return false;
    tx.update(ref, { schoolDomain: null });
    return true;
  });
}

export async function loadSchool(db, domain) {
  if (!domain) return null;
  const [schoolSnap, staffSnap] = await Promise.all([
    db.collection('schools').doc(domain).get(),
    staffRef(db, domain).get(),
  ]);
  const school = schoolSnap.data();
  if (!school) return null;
  if (hasLegacy(school)) await migrateStaff(db, domain);
  return { ...school, ...(staffSnap.data() ?? {}) };
}
