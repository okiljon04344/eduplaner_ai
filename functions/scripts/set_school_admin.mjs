// Maktab admini (管理者) qo'shish / olib tashlash.
//
// Default: DRY-RUN — hech narsa o'zgartirmaydi.
// Ishlatish (functions/ papkasida):
//   node scripts/set_school_admin.mjs --email xxx@ihit.ac.jp            (ko'rish)
//   node scripts/set_school_admin.mjs --email xxx@ihit.ac.jp --apply    (qo'shish)
//   node scripts/set_school_admin.mjs --email xxx@ihit.ac.jp --revoke --apply  (olib tashlash, testdan keyin)
//
// Maktab domeni email'dan olinadi (Cloud Functions'dagi requireSchoolAdmin bilan bir xil):
// shuning uchun faqat maktab domenidagi email ishlaydi.

import { initializeApp, applicationDefault } from 'firebase-admin/app';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import { getAuth } from 'firebase-admin/auth';

const PROJECT_ID = 'eduplannerai-97365';

const argv = process.argv.slice(2);
const emailIdx = argv.indexOf('--email');
const email = emailIdx >= 0 ? String(argv[emailIdx + 1] ?? '').trim().toLowerCase() : '';
const apply = argv.includes('--apply');
const revoke = argv.includes('--revoke');

if (!email || !email.includes('@')) {
  console.error('Kerak: --email <maktab-email> [--revoke] [--apply]');
  process.exit(1);
}
const domain = email.split('@')[1];

initializeApp({ credential: applicationDefault(), projectId: PROJECT_ID });
const db = getFirestore();

try {
  const user = await getAuth().getUserByEmail(email);
  const schoolRef = db.collection('schools').doc(domain);
  const snap = await schoolRef.get();
  if (!snap.exists) {
    console.error(`schools/${domain} topilmadi. Bu email maktab domeniga tegishli emas.`);
    process.exit(1);
  }
  const admins = snap.data().admins ?? [];
  const isAdmin = admins.includes(user.uid);

  console.log(`\nEmail   : ${email}`);
  console.log(`uid     : ${user.uid}`);
  console.log(`Tasdiqlangan email: ${user.emailVerified ? 'ha' : "YO'Q — admin bo'lsa ham server rad etadi"}`);
  console.log(`Maktab  : schools/${domain}`);
  console.log(`Hozir admin: ${isAdmin ? 'ha' : "yo'q"}  (jami adminlar: ${admins.length})`);
  console.log(`Amal    : ${revoke ? 'OLIB TASHLASH' : "QO'SHISH"}  ${apply ? '' : '(DRY-RUN)'}\n`);

  if (!apply) {
    console.log("DRY-RUN tugadi. To'g'ri bo'lsa, oxiriga --apply qo'shing.\n");
    process.exit(0);
  }
  if (!revoke && isAdmin) {
    console.log('Allaqachon admin. Hech narsa o\'zgarmadi.\n');
    process.exit(0);
  }
  if (revoke && !isAdmin) {
    console.log('Admin emas. Hech narsa o\'zgarmadi.\n');
    process.exit(0);
  }
  await schoolRef.update({
    admins: revoke ? FieldValue.arrayRemove(user.uid) : FieldValue.arrayUnion(user.uid),
  });
  console.log(`✅ ${revoke ? 'Olib tashlandi' : "Qo'shildi"}. Ilovadan chiqib, qayta kiring.\n`);
} catch (e) {
  console.error('Xato:', e.message ?? e);
  process.exit(1);
}
