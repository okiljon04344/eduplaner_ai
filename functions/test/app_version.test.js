import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  ALLOWED_APP_DISTRIBUTION_HOSTS,
  MAX_NOTES_LENGTH,
  buildAppConfigPayload,
  isAllowedDownloadUrl,
  parseStrictBuildNumber,
  resolveTargetPlatforms,
} from '../school/app_version.js';

test('isAllowedDownloadUrl permits only official Firebase App Distribution HTTPS hosts', () => {
  assert.equal(isAllowedDownloadUrl('https://appdistribution.firebase.dev/i/abc123'), true);
  assert.equal(
    isAllowedDownloadUrl('https://appdistribution.firebase.google.com/testerapps/1:123:android:abc/releases/r1'),
    true,
  );
  assert.equal(isAllowedDownloadUrl('http://appdistribution.firebase.dev/i/abc123'), false);
  assert.equal(isAllowedDownloadUrl('https://evil.example.com/app.apk'), false);
  assert.equal(isAllowedDownloadUrl('https://evil.appdistribution.firebase.dev/i/abc'), false);
  assert.equal(isAllowedDownloadUrl('https://appdistribution.firebase.dev@evil.com/i/abc'), false);
  assert.equal(isAllowedDownloadUrl(''), false);
  assert.equal(ALLOWED_APP_DISTRIBUTION_HOSTS.length, 2);
});

test('parseStrictBuildNumber rejects negative, decimal, and non-numeric values', () => {
  assert.equal(parseStrictBuildNumber(0), 0);
  assert.equal(parseStrictBuildNumber(42), 42);
  assert.equal(parseStrictBuildNumber('15'), 15);
  assert.throws(() => parseStrictBuildNumber(-1));
  assert.throws(() => parseStrictBuildNumber(1.5));
  assert.throws(() => parseStrictBuildNumber('1.5'));
  assert.throws(() => parseStrictBuildNumber('abc'));
  assert.throws(() => parseStrictBuildNumber(null));
});

test('resolveTargetPlatforms accepts android, web, both only', () => {
  assert.deepEqual(resolveTargetPlatforms('android'), ['android']);
  assert.deepEqual(resolveTargetPlatforms('web'), ['web']);
  assert.deepEqual(resolveTargetPlatforms('both'), ['android', 'web']);
  assert.throws(() => resolveTargetPlatforms('ios'));
  assert.throws(() => resolveTargetPlatforms(''));
});

test('buildAppConfigPayload preserves existing minBuild and downloadUrl unless overridden', () => {
  const existing = {
    latestBuild: 2,
    minBuild: 1,
    downloadUrl: 'https://appdistribution.firebase.dev/i/invite1',
    notes: 'old',
  };
  const next = buildAppConfigPayload({
    platform: 'android',
    latestBuild: '3',
    notes: 'バグ修正',
    existing,
  });
  assert.deepEqual(next, {
    latestBuild: 3,
    minBuild: 1,
    downloadUrl: 'https://appdistribution.firebase.dev/i/invite1',
    notes: 'バグ修正',
  });
});

test('buildAppConfigPayload with force bumps minBuild to latestBuild', () => {
  const next = buildAppConfigPayload({
    platform: 'web',
    latestBuild: 5,
    force: true,
    notes: '重要な修正',
    existing: { latestBuild: 4, minBuild: 1, downloadUrl: '', notes: '' },
  });
  assert.deepEqual(next, {
    latestBuild: 5,
    minBuild: 5,
    downloadUrl: '',
    notes: '重要な修正',
  });
});

test('buildAppConfigPayload rejects invalid minBuild, missing/disallowed URL, non-empty web URL, and oversized notes', () => {
  assert.throws(() => buildAppConfigPayload({
    platform: 'web',
    latestBuild: 2,
    minBuild: 3,
  }));
  // Android without --download-url and without existing downloadUrl must fail
  assert.throws(
    () => buildAppConfigPayload({
      platform: 'android',
      latestBuild: 2,
    }),
    /downloadUrl/,
  );
  assert.throws(
    () => buildAppConfigPayload({
      platform: 'android',
      latestBuild: 2,
      existing: { latestBuild: 1, minBuild: 1, downloadUrl: '', notes: '' },
    }),
    /downloadUrl/,
  );
  assert.throws(() => buildAppConfigPayload({
    platform: 'android',
    latestBuild: 2,
    downloadUrl: 'https://malicious.example.com/apk',
  }));
  assert.throws(() => buildAppConfigPayload({
    platform: 'web',
    latestBuild: 2,
    downloadUrl: 'https://appdistribution.firebase.dev/i/invite1',
  }));
  assert.throws(() => buildAppConfigPayload({
    platform: 'web',
    latestBuild: 2,
    notes: 'あ'.repeat(MAX_NOTES_LENGTH + 1),
  }));
});
