// Update Firestore `app_config/{android|web}` via Firebase Admin SDK.
//
// Default: DRY-RUN — prints all planned changes without writing anything.
// Pass `--apply` to commit the changes.
//
// Usage (from project root or functions/):
//   node functions/scripts/set_app_version.mjs --platform web --build 2 --notes "バグ修正"
//   node functions/scripts/set_app_version.mjs --platform web --build 2 --notes "バグ修正" --apply
//   node functions/scripts/set_app_version.mjs --platform android --build 2 \
//     --download-url "https://appdistribution.firebase.dev/i/..." --apply
//   node functions/scripts/set_app_version.mjs --platform both --build 3 --force --apply

import { initializeApp, applicationDefault } from 'firebase-admin/app';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import {
  buildAppConfigPayload,
  resolveTargetPlatforms,
} from '../school/app_version.js';

const PROJECT_ID = 'eduplannerai-97365';

function readFlagValue(argv, flag) {
  const idx = argv.indexOf(flag);
  if (idx < 0) return undefined;
  const val = argv[idx + 1];
  if (val === undefined || val.startsWith('--')) {
    throw new Error(`${flag} requires a value.`);
  }
  return val;
}

const argv = process.argv.slice(2);
if (argv.includes('--help') || argv.includes('-h')) {
  console.log(
    'Usage: node set_app_version.mjs --platform <android|web|both> --build <int> ' +
    '[--min-build <int>] [--force] [--notes <text>] [--download-url <https-url>] [--apply]',
  );
  process.exit(0);
}

let platforms;
let latestBuild;
let minBuild;
let force;
let notes;
let downloadUrl;
let apply;

try {
  platforms = resolveTargetPlatforms(readFlagValue(argv, '--platform'));
  latestBuild = readFlagValue(argv, '--build');
  if (latestBuild === undefined) {
    throw new Error('--build <int> is required.');
  }
  minBuild = readFlagValue(argv, '--min-build');
  force = argv.includes('--force');
  notes = readFlagValue(argv, '--notes');
  downloadUrl = readFlagValue(argv, '--download-url');
  apply = argv.includes('--apply');
} catch (err) {
  console.error('Invalid arguments:', err.message);
  process.exit(1);
}

initializeApp({ credential: applicationDefault(), projectId: PROJECT_ID });
const db = getFirestore();

try {
  const plans = [];
  for (const platform of platforms) {
    const ref = db.collection('app_config').doc(platform);
    const snap = await ref.get();
    const existing = snap.exists ? snap.data() : null;
    const next = buildAppConfigPayload({
      platform,
      latestBuild,
      minBuild,
      force,
      downloadUrl: platform === 'android' ? downloadUrl : undefined,
      notes,
      existing,
    });
    plans.push({ platform, ref, existing, next });
  }

  console.log(`\nMode: ${apply ? 'APPLY' : 'DRY-RUN (no writes)'}`);
  for (const { platform, existing, next } of plans) {
    console.log(`\n--- app_config/${platform} ---`);
    console.log('Before:', existing ? JSON.stringify({
      latestBuild: existing.latestBuild ?? null,
      minBuild: existing.minBuild ?? null,
      downloadUrl: existing.downloadUrl ?? '',
      notes: existing.notes ?? '',
    }) : '(does not exist)');
    console.log('After :', JSON.stringify(next));
  }

  if (!apply) {
    console.log('\nDRY-RUN complete. Re-run with --apply to write changes.\n');
    process.exit(0);
  }

  for (const { platform, ref, next } of plans) {
    await ref.set({
      ...next,
      updatedAt: FieldValue.serverTimestamp(),
    });
    console.log(`Updated app_config/${platform} (latestBuild=${next.latestBuild}, minBuild=${next.minBuild})`);
  }
  console.log('');
} catch (err) {
  console.error('Failed:', err.message ?? err);
  process.exit(1);
}
