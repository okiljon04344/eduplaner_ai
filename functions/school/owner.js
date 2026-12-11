import { FieldValue } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { logger } from 'firebase-functions';
import { loadSchool } from './staff.js';

/**
 * Owner (developer) authorization, audit logging, and student-exclusion helpers.
 *
 * Defense-in-depth requirements (R002):
 *   1. Multi-factor owner gate: strict boolean custom claim `owner === true`,
 *      `email_verified === true`, `firebase.sign_in_provider === 'google.com'`,
 *      AND caller's email present in the `OWNER_EMAILS` server parameter.
 *   2. Immediate revocation: verifies live Admin SDK user record (`disabled`,
 *      `customClaims.owner === true`, and `auth_time >= tokensValidAfterTime`).
 *   3. Recent login: dangerous mutations require `auth_time` within 1 hour.
 *   4. App Check: required on owner calls (except school-link.html callables).
 *   5. Audit logging: records BOTH successful mutations and ALL denied owner
 *      attempts to `owner_audit` with `uid` only (never email or token).
 *   6. Student exclusion: excludes owner UIDs from student lists in chunks of
 *      100 via `auth.getUsers(...)`.
 */

export const OWNER_REAUTH_MAX_AGE_SEC = 3600;
export const GET_USERS_BATCH_SIZE = 100;
export const REAUTH_REQUIRED_MESSAGE = 'REAUTH_REQUIRED';

const DOMAIN_RE =
  /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$/;

/** Parses comma-separated owner emails into a deduplicated lowercase list. */
export function parseOwnerEmails(raw) {
  return [...new Set(
    String(raw ?? '')
      .split(',')
      .map((e) => e.trim().toLowerCase())
      .filter(Boolean),
  )];
}

/**
 * True when the caller's token carries any truthy/non-null `owner` claim
 * (including spoofed non-boolean values like `'true'` or `1`), so invalid
 * attempts are routed through the owner verifier and logged as denied.
 */
export function hasOwnerClaimAttempt(token) {
  return Boolean(
    token
    && Object.prototype.hasOwnProperty.call(token, 'owner')
    && token.owner !== false
    && token.owner !== null
    && token.owner !== undefined,
  );
}

/** Validates a school domain string (no slashes, valid DNS-like host). */
export function normalizeSchoolDomain(raw) {
  if (typeof raw !== 'string') return '';
  const d = raw.trim().toLowerCase();
  if (!d || d.length > 253 || !DOMAIN_RE.test(d)) return '';
  return d;
}

/**
 * Writes an entry to `owner_audit`. Never stores emails, tokens, or claims.
 * Best-effort wrapper around failures so a logging glitch never masks an auth
 * rejection, while still awaiting writes in normal execution.
 */
export async function recordOwnerAudit(
  db,
  { uid, domain = null, action = '', targetId = null, result = 'ok', reason = null, now = null },
) {
  if (!db) return;
  const entry = {
    uid: String(uid ?? ''),
    domain: domain ? String(domain) : null,
    action: String(action ?? ''),
    targetId: targetId != null ? String(targetId).slice(0, 200) : null,
    result: result === 'denied' ? 'denied' : 'ok',
    at: typeof now === 'function' ? now() : FieldValue.serverTimestamp(),
  };
  if (reason) entry.reason = String(reason).slice(0, 100);
  try {
    await db.collection('owner_audit').doc().set(entry);
  } catch (err) {
    logger.warn('owner_audit write failed', { message: String(err?.message ?? '').slice(0, 200) });
  }
}

/**
 * Verifies an owner caller and returns `{ domain, school }`.
 * Every failure logs a `denied` record to `owner_audit` before throwing.
 */
export async function verifyOwnerAccess({
  request,
  ownerEmails = [],
  action = '',
  targetId = null,
  requireRecentAuth = false,
  enforceAppCheck = true,
  auth,
  db,
  now = () => new Date(),
  auditNow = null,
}) {
  const uid = request?.auth?.uid ?? '';
  const token = request?.auth?.token ?? {};
  const rawDomain = typeof request?.data?.domain === 'string'
    ? request.data.domain.trim().toLowerCase()
    : '';
  const auditDomain = rawDomain && rawDomain.length <= 253 ? rawDomain : null;

  const deny = async (code, message, reason) => {
    await recordOwnerAudit(db, {
      uid,
      domain: auditDomain,
      action,
      targetId,
      result: 'denied',
      reason,
      now: auditNow,
    });
    throw new HttpsError(code, message);
  };

  if (token.owner !== true) {
    await deny('permission-denied', 'Owner access denied.', 'invalid-owner-claim');
  }
  if (token.email_verified !== true) {
    await deny('permission-denied', 'Verified email required.', 'email-unverified');
  }
  if (token.firebase?.sign_in_provider !== 'google.com') {
    await deny('permission-denied', 'Google sign-in required.', 'non-google-provider');
  }

  const callerEmail = String(token.email ?? '').trim().toLowerCase();
  if (!callerEmail || !ownerEmails.includes(callerEmail)) {
    await deny('permission-denied', 'Owner access denied.', 'not-in-owner-emails');
  }

  if (enforceAppCheck && !request?.app) {
    await deny(
      'failed-precondition',
      'App verification failed. Update the app and try again.',
      'app-check-missing',
    );
  }

  let userRecord;
  try {
    userRecord = await auth.getUser(uid);
  } catch {
    await deny('unauthenticated', 'Session revoked. Please sign in again.', 'user-lookup-failed');
  }

  if (userRecord.disabled || userRecord.customClaims?.owner !== true) {
    await deny('permission-denied', 'Owner access revoked.', 'owner-claim-revoked');
  }

  const authTimeSec = Number(token.auth_time);
  if (!Number.isFinite(authTimeSec) || authTimeSec <= 0) {
    await deny('unauthenticated', 'Invalid authentication session.', 'invalid-auth-time');
  }

  if (userRecord.tokensValidAfterTime) {
    const validAfterMs = Date.parse(userRecord.tokensValidAfterTime);
    if (Number.isFinite(validAfterMs)) {
      const validAfterSec = Math.floor(validAfterMs / 1000);
      if (authTimeSec < validAfterSec) {
        await deny('unauthenticated', 'Session revoked. Please sign in again.', 'token-revoked');
      }
    }
  }

  if (requireRecentAuth) {
    const nowSec = Math.floor(now().getTime() / 1000);
    if (nowSec - authTimeSec > OWNER_REAUTH_MAX_AGE_SEC) {
      await deny('failed-precondition', REAUTH_REQUIRED_MESSAGE, 'reauth-required');
    }
  }

  const domain = normalizeSchoolDomain(rawDomain);
  if (!domain) {
    await deny('invalid-argument', 'A valid school domain is required.', 'invalid-domain');
  }

  // loadSchool merges school_staff/{domain} (admins, teachers, file) into the
  // school doc, the same view a teacher or admin caller gets.
  // UZ: loadSchool school_staff/{domain} (admins, teachers, file) ni maktab hujjatiga
  // qo'shadi: o'qituvchi yoki admin chaqiruvchi oladigan ko'rinishning o'zi.
  const school = await loadSchool(db, domain);
  if (!school) {
    await deny('not-found', 'School not found.', 'school-not-found');
  }

  return { domain, school };
}

/**
 * Excludes Firestore user docs whose Auth record carries `customClaims.owner === true`.
 * Queries Firebase Auth `getUsers` in batches of 100 (the Admin SDK limit).
 * Fails open on `getUsers` errors so notifications, assignment distribution,
 * and class-size queries are never blocked by transient Auth API failures
 * (rules and `set_owner.mjs` already prevent owners from setting `schoolDomain`).
 */
export async function filterOutOwnerUsers(docs, { auth } = {}) {
  if (!auth || !Array.isArray(docs) || docs.length === 0) return docs ?? [];

  const uniqueUids = [...new Set(docs.map((d) => d.id).filter(Boolean))];
  const ownerUids = new Set();

  try {
    for (let i = 0; i < uniqueUids.length; i += GET_USERS_BATCH_SIZE) {
      const chunk = uniqueUids.slice(i, i + GET_USERS_BATCH_SIZE);
      const res = await auth.getUsers(chunk.map((uid) => ({ uid })));
      for (const user of res?.users ?? []) {
        if (user?.customClaims?.owner === true) {
          ownerUids.add(user.uid);
        }
      }
    }
  } catch (err) {
    logger.warn('filterOutOwnerUsers getUsers failed; proceeding without owner filter', {
      code: typeof err?.code === 'string' ? err.code : 'unknown',
      batches: Math.ceil(uniqueUids.length / GET_USERS_BATCH_SIZE),
    });
    return docs;
  }

  if (ownerUids.size === 0) return docs;
  return docs.filter((d) => !ownerUids.has(d.id));
}

/**
 * Returns true if the given email belongs to a Firebase Auth user with
 * `customClaims.owner === true`. Missing users return false.
 */
export async function isOwnerAccountByEmail(auth, email) {
  if (!auth || !email) return false;
  try {
    const user = await auth.getUserByEmail(email);
    return user?.customClaims?.owner === true;
  } catch (err) {
    if (err?.code === 'auth/user-not-found') return false;
    throw err;
  }
}
