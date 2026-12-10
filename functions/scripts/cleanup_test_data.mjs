// Test ma'lumotlarini tozalash skripti (校内テスト前のテストデータ削除)
//
// Default: DRY-RUN — hech narsa o'chirmaydi, faqat ro'yxat chiqaradi.
// O'chirish uchun oxiriga --apply qo'shing.
//
// Ishlatish (functions/ papkasida):
//   node scripts/cleanup_test_data.mjs --domain <maktab-domeni> --before 2026-12-04
//   node scripts/cleanup_test_data.mjs --domain <maktab-domeni> --before 2026-12-04 --apply
//
// Nimani tozalaydi (domain bo'yicha, createdAt/at < --before):
//   1. school_notices  (+ shu お知らせ uchun school_reads)
//   2. school_assignments (+ talabalar nusxalari `assignments` va `school_assignment_progress`)
//   3. --include-changes berilsa: school_changes feed ichidagi eski elementlar (at < --before)
//      (Default o'chirilmaydi: feed'da Sheets sinxronidan kelgan haqiqiy 変更lar bor)
//   4. --personal-uid berilsa: o'sha foydalanuvchining sourceId'siz shaxsiy 課題lari
// Tegmaydi: 時間割 (school_days, school_weeks), school_overrides, users, schools.
// school_overrides faqat ro'yxatda ko'rsatiladi — ularni ilovadagi o'qituvchi ekranidan o'chiring.

import { initializeApp, applicationDefault } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { getAuth } from 'firebase-admin/auth';
import { noticeReadTarget } from '../school/overrides.js';

const PROJECT_ID = 'eduplannerai-97365';
const BATCH_MAX = 400;

function parseArgs(argv) {
  const args = { apply: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--apply') args.apply = true;
    else if (a === '--domain') args.domain = argv[++i];
    else if (a === '--before') args.before = argv[++i];
    else if (a === '--personal-uid') args.personalUid = argv[++i];
    else if (a === '--include-changes') args.includeChanges = true;
    else if (a === '--personal-email') args.personalEmail = argv[++i];
  }
  return args;
}

const args = parseArgs(process.argv.slice(2));

// --list-domains: Firestore'dagi maktab domenlarini ko'rsatadi (hech narsa o'zgartirmaydi).
if (process.argv.includes('--list-domains')) {
  initializeApp({ credential: applicationDefault(), projectId: PROJECT_ID });
  const snap = await getFirestore().collection('schools').get();
  console.log(`\nschools kolleksiyasidagi domenlar (${snap.size} ta):`);
  for (const d of snap.docs) console.log(`  - ${d.id}`);
  console.log('');
  process.exit(0);
}

if (!args.domain || !args.before || !/^\d{4}-\d{2}-\d{2}$/.test(args.before)) {
  console.error('Kerak: --domain <domen> --before YYYY-MM-DD  [--personal-email <email> | --personal-uid <uid>] [--apply]');
  process.exit(1);
}

// --before sanasi Yaponiya vaqti bo'yicha 00:00 deb olinadi.
const cutoff = new Date(`${args.before}T00:00:00+09:00`);
if (Number.isNaN(cutoff.getTime())) {
  console.error('--before sanasi noto\'g\'ri.');
  process.exit(1);
}

initializeApp({ credential: applicationDefault(), projectId: PROJECT_ID });
const db = getFirestore();

// --personal-email berilsa, uid'ni Firebase Auth'dan topamiz.
if (args.personalEmail && !args.personalUid) {
  try {
    const user = await getAuth().getUserByEmail(args.personalEmail);
    args.personalUid = user.uid;
    console.log(`Email ${args.personalEmail} → uid ${user.uid}`);
  } catch (e) {
    console.error(`Email bo'yicha foydalanuvchi topilmadi: ${e.message ?? e}`);
    process.exit(1);
  }
}

const toDate = (v) => (v && typeof v.toDate === 'function' ? v.toDate() : null);
const fmt = (v) => toDate(v)?.toISOString() ?? '(sana yo\'q)';

/** Deletes every doc ref in chunks. Only runs with --apply. */
async function deleteRefs(refs) {
  for (let i = 0; i < refs.length; i += BATCH_MAX) {
    const batch = db.batch();
    for (const r of refs.slice(i, i + BATCH_MAX)) batch.delete(r);
    await batch.commit();
  }
}

async function main() {
  console.log(`\nLoyiha: ${PROJECT_ID}`);
  console.log(`Domen : ${args.domain}`);
  console.log(`Chegara: ${cutoff.toISOString()} (${args.before} 00:00 JST) dan oldingilar`);
  console.log(`Rejim : ${args.apply ? '⚠️  APPLY — O\'CHIRILADI' : 'DRY-RUN — hech narsa o\'chirilmaydi'}\n`);

  const toDelete = [];

  // 1. お知らせ
  // Index talab qilmasligi uchun faqat domain bo'yicha olib, sanani shu yerda filtrlaymiz.
  const isBefore = (v) => {
    const dt = toDate(v);
    return dt !== null && dt < cutoff;
  };
  const noticesAll = await db.collection('school_notices')
    .where('domain', '==', args.domain)
    .get();
  const notices = noticesAll.docs.filter((d) => isBefore(d.data().createdAt));
  console.log(`[1] school_notices: ${notices.length} ta (jami ${noticesAll.size} tadan)`);
  for (const d of notices) {
    console.log(`    - ${d.id}  "${d.data().title ?? ''}"  ${fmt(d.data().createdAt)}`);
    toDelete.push(d.ref);
    const reads = await db.collection('school_reads')
      .where('domain', '==', args.domain)
      .where('target', '==', noticeReadTarget(d.id))
      .get();
    reads.docs.forEach((r) => toDelete.push(r.ref));
    if (reads.size) console.log(`      (+ ${reads.size} ta school_reads)`);
  }

  // 2. Tarqatilgan 課題
  const saAll = await db.collection('school_assignments')
    .where('domain', '==', args.domain)
    .get();
  const sa = saAll.docs.filter((d) => isBefore(d.data().createdAt));
  console.log(`\n[2] school_assignments: ${sa.length} ta (jami ${saAll.size} tadan)`);
  for (const d of sa) {
    const copies = await db.collection('assignments').where('sourceId', '==', d.id).get();
    const progress = await db.collection('school_assignment_progress').where('sourceId', '==', d.id).get();
    console.log(`    - ${d.id}  "${d.data().title ?? ''}"  ${fmt(d.data().createdAt)}  (nusxa: ${copies.size}, progress: ${progress.size})`);
    toDelete.push(d.ref);
    copies.docs.forEach((c) => toDelete.push(c.ref));
    progress.docs.forEach((p) => toDelete.push(p.ref));
  }

  // 3. 変更 feed (school_changes ichidagi items massivi)
  const feeds = await db.collection('school_changes')
    .where('__name__', '>=', `${args.domain}_`)
    .where('__name__', '<', `${args.domain}_`)
    .get();
  const feedUpdates = [];
  console.log(`\n[3] school_changes feed: ${feeds.size} ta hujjat${args.includeChanges ? '' : ' (faqat ko\'rsatiladi — o\'chirish uchun --include-changes)'}`);
  for (const d of feeds.docs) {
    const items = Array.isArray(d.data().items) ? d.data().items : [];
    const keep = items.filter((it) => {
      const at = toDate(it?.at);
      return at !== null && at >= cutoff;
    });
    const removed = items.length - keep.length;
    console.log(`    - ${d.id}: ${items.length} ta elementdan ${removed} tasi olib tashlanadi`);
    if (removed > 0 && args.includeChanges) feedUpdates.push({ ref: d.ref, keep });
  }

  // 4. Shaxsiy 課題 (ixtiyoriy)
  if (args.personalUid) {
    const personal = await db.collection('assignments')
      .where('userId', '==', args.personalUid)
      .get();
    const own = personal.docs.filter((d) => !d.data().sourceId);
    console.log(`\n[4] Shaxsiy 課題 (uid=${args.personalUid}, sourceId yo'q): ${own.length} ta`);
    for (const d of own) {
      console.log(`    - ${d.id}  "${d.data().title ?? ''}"  muddat: ${fmt(d.data().dueDate)}`);
      toDelete.push(d.ref);
    }
  }

  // Faqat ko'rsatish: school_overrides (時間割ga ta'sir qiladi, skript o'chirmaydi)
  const ov = await db.collection('school_overrides').where('domain', '==', args.domain).get();
  console.log(`\n[i] school_overrides: ${ov.size} ta (skript o'chirmaydi — ilovadan o'chiring)`);
  for (const d of ov.docs) {
    console.log(`    - ${d.id}  sana: ${d.data().date}  davr: ${Object.keys(d.data().items ?? {}).join(', ')}`);
  }

  console.log(`\nJami o'chiriladigan hujjat: ${toDelete.length}, yangilanadigan feed: ${feedUpdates.length}`);

  if (!args.apply) {
    console.log('\nDRY-RUN tugadi. Ro\'yxat to\'g\'ri bo\'lsa, xuddi shu buyruqni oxiriga --apply qo\'shib qayta ishga tushiring.\n');
    return;
  }

  await deleteRefs(toDelete);
  for (const f of feedUpdates) await f.ref.update({ items: f.keep });
  console.log('\n✅ O\'chirildi.\n');
}

main().catch((e) => {
  console.error('Xato:', e.message ?? e);
  process.exit(1);
});
