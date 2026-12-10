/**
 * Validation and update planning for Firestore `app_config/{platform}` documents.
 *
 * Shared by `functions/scripts/set_app_version.mjs` and unit tests so client
 * and operator tooling enforce identical invariants.
 */

export const ALLOWED_PLATFORMS = ['android', 'web'];

export const ALLOWED_APP_DISTRIBUTION_HOSTS = [
  'appdistribution.firebase.dev',
  'appdistribution.firebase.google.com',
];

export const MAX_NOTES_LENGTH = 200;

/**
 * Returns true when `url` is a valid `https://` URL on an official Firebase
 * App Distribution host without embedded credentials.
 */
export function isAllowedDownloadUrl(url) {
  if (typeof url !== 'string') return false;
  const trimmed = url.trim();
  if (!trimmed) return false;
  let parsed;
  try {
    parsed = new URL(trimmed);
  } catch {
    return false;
  }
  if (parsed.protocol !== 'https:') return false;
  if (parsed.username || parsed.password) return false;
  return ALLOWED_APP_DISTRIBUTION_HOSTS.includes(parsed.hostname.toLowerCase());
}

/**
 * Parses a strict non-negative integer build number from CLI or Firestore data.
 */
export function parseStrictBuildNumber(value, name = 'build') {
  if (typeof value === 'number') {
    if (!Number.isInteger(value) || value < 0) {
      throw new Error(`${name} must be a non-negative integer.`);
    }
    return value;
  }
  if (typeof value === 'string' && /^\d+$/.test(value.trim())) {
    const n = Number(value.trim());
    if (Number.isSafeInteger(n) && n >= 0) return n;
  }
  throw new Error(`${name} must be a non-negative integer.`);
}

/**
 * Resolves `--platform` CLI flag into the concrete list of target doc IDs.
 */
export function resolveTargetPlatforms(platform) {
  const p = String(platform ?? '').trim().toLowerCase();
  if (p === 'both') return [...ALLOWED_PLATFORMS];
  if (ALLOWED_PLATFORMS.includes(p)) return [p];
  throw new Error('platform must be one of: android, web, both.');
}

/**
 * Validates and builds the next `app_config/{platform}` document payload.
 *
 * - `latestBuild` and `minBuild` must be non-negative integers with
 *   `minBuild <= latestBuild`.
 * - For `web`, `downloadUrl` must be empty.
 * - For `android`, `downloadUrl` (either supplied or preserved from existing
 *   doc) must be empty or match `ALLOWED_APP_DISTRIBUTION_HOSTS` over HTTPS.
 * - `notes` is plain text trimmed and must be at most 200 characters.
 */
export function buildAppConfigPayload({
  platform,
  latestBuild,
  minBuild,
  force = false,
  downloadUrl,
  notes,
  existing = null,
}) {
  if (!ALLOWED_PLATFORMS.includes(platform)) {
    throw new Error(`Unsupported platform: ${platform}`);
  }

  const nextLatest = parseStrictBuildNumber(latestBuild, 'latestBuild');

  let nextMin;
  if (force) {
    nextMin = nextLatest;
  } else if (minBuild !== undefined && minBuild !== null) {
    nextMin = parseStrictBuildNumber(minBuild, 'minBuild');
  } else if (existing && Number.isInteger(existing.minBuild) && existing.minBuild >= 0) {
    nextMin = existing.minBuild;
  } else {
    nextMin = Math.min(1, nextLatest);
  }

  if (nextMin > nextLatest) {
    throw new Error(`minBuild (${nextMin}) cannot exceed latestBuild (${nextLatest}).`);
  }

  let nextUrl = '';
  if (platform === 'web') {
    if (downloadUrl !== undefined && downloadUrl !== null && String(downloadUrl).trim() !== '') {
      throw new Error('downloadUrl must be empty for web.');
    }
    nextUrl = '';
  } else {
    const candidate = downloadUrl !== undefined && downloadUrl !== null
      ? String(downloadUrl).trim()
      : (typeof existing?.downloadUrl === 'string' ? existing.downloadUrl.trim() : '');
    if (candidate === '') {
      throw new Error(
        'downloadUrl が必要です。android の初回設定または未設定時は --download-url で App Distribution の URL を指定してください。',
      );
    }
    if (!isAllowedDownloadUrl(candidate)) {
      throw new Error(
        `downloadUrl must use https:// on an official App Distribution host (${ALLOWED_APP_DISTRIBUTION_HOSTS.join(', ')}).`,
      );
    }
    nextUrl = candidate;
  }

  const rawNotes = notes !== undefined && notes !== null
    ? notes
    : (typeof existing?.notes === 'string' ? existing.notes : '');
  if (typeof rawNotes !== 'string') {
    throw new Error('notes must be a string.');
  }
  const nextNotes = rawNotes.trim();
  if ([...nextNotes].length > MAX_NOTES_LENGTH) {
    throw new Error(`notes must be at most ${MAX_NOTES_LENGTH} characters.`);
  }

  return {
    latestBuild: nextLatest,
    minBuild: nextMin,
    downloadUrl: nextUrl,
    notes: nextNotes,
  };
}
