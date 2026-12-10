#!/usr/bin/env bash
set -euo pipefail

# EduPlanner AI release script (Web + Android App Distribution)
#
# ── RECAPTCHA_SITE_KEY の設定方法（Web の App Check に必須）────────────────
# 次のいずれかに reCAPTCHA v3 サイトキーを設定してください（キーが空だと中止します）:
#   1. 環境変数:
#        export RECAPTCHA_SITE_KEY="<site-key>"
#   2. リポジトリ直下の git 管理外ファイル `.env.release`（.gitignore の `.env.*` で除外済み）:
#        RECAPTCHA_SITE_KEY=<site-key>
#   （※ `.env.local.json` に "RECAPTCHA_SITE_KEY" がある場合もフォールバックとして参照します）
#
# ── 使い方 ────────────────────────────────────────────────────────────────
#   ./scripts/release.sh --group <tester-group> --notes "<release-notes>" \
#     [--version <x.y.z>] [--force] [--download-url <https://appdistribution...>]
#
# 初回リリース時（Firestore の app_config/android に downloadUrl が未設定のとき）は
# `--download-url` の指定が必須です。Hosting デプロイより前に事前検証するため、
# 未設定のまま途中で止まることはありません。
#
# Never stores secrets or echoes key/token values. Does NOT run git commit/tag automatically.

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBSPEC="${PROJECT_ROOT}/pubspec.yaml"
ENV_RELEASE="${PROJECT_ROOT}/.env.release"
ENV_LOCAL_JSON="${PROJECT_ROOT}/.env.local.json"
ANDROID_APP_ID="1:351731284172:android:a2de2152df881b89582a69"
HOSTING_URL="https://eduplannerai-97365.web.app"

GROUP=""
NOTES=""
VERSION_OVERRIDE=""
FORCE=false
DOWNLOAD_URL=""

usage() {
  cat <<'EOF'
Usage:
  ./scripts/release.sh --group <tester-group> --notes "<release-notes>" [options]

Options:
  --group <name>          Firebase App Distribution tester group (required)
  --notes <text>          Release notes (plain text, max 200 chars, required)
  --version <x.y.z>       Override pubspec version name (optional)
  --force                 Also update minBuild to force update (asks confirmation)
  --download-url <url>    Set/override app_config/android.downloadUrl (required on first release)
  -h, --help              Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --group)
      GROUP="${2:-}"
      shift 2
      ;;
    --notes)
      NOTES="${2:-}"
      shift 2
      ;;
    --version)
      VERSION_OVERRIDE="${2:-}"
      shift 2
      ;;
    --force)
      FORCE=true
      shift
      ;;
    --download-url)
      DOWNLOAD_URL="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "${GROUP}" ]]; then
  echo "Error: --group is required." >&2
  exit 1
fi
if [[ -z "${NOTES}" ]]; then
  echo "Error: --notes is required." >&2
  exit 1
fi
if [[ -n "${VERSION_OVERRIDE}" && ! "${VERSION_OVERRIDE}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Error: --version must match X.Y.Z (e.g. 1.0.1)." >&2
  exit 1
fi

FLUTTER_BIN="$(command -v flutter || true)"
if [[ -z "${FLUTTER_BIN}" ]]; then
  echo "Error: flutter command not found in PATH." >&2
  exit 1
fi
command -v firebase >/dev/null 2>&1 || { echo "Error: firebase CLI not found in PATH." >&2; exit 1; }
command -v node >/dev/null 2>&1 || { echo "Error: node not found in PATH." >&2; exit 1; }

NOTES_LEN=$(node -e "console.log([...process.argv[1].trim()].length)" "${NOTES}")
if (( NOTES_LEN > 200 )); then
  echo "Error: --notes must be at most 200 characters (got ${NOTES_LEN})." >&2
  exit 1
fi

# Resolve RECAPTCHA_SITE_KEY without executing shell files or echoing its value.
SITE_KEY="${RECAPTCHA_SITE_KEY:-}"
if [[ -z "${SITE_KEY}" && -f "${ENV_RELEASE}" ]]; then
  SITE_KEY="$(node -e "
const fs = require('fs');
const lines = fs.readFileSync(process.argv[1], 'utf8').split(/\r?\n/);
for (const line of lines) {
  const m = line.match(/^\s*(?:export\s+)?RECAPTCHA_SITE_KEY\s*=\s*(.*)\s*$/);
  if (m) {
    const val = m[1].trim().replace(/^(['\"])(.*)\1$/, '\$2').trim();
    if (val) { process.stdout.write(val); break; }
  }
}
" "${ENV_RELEASE}")"
fi
if [[ -z "${SITE_KEY}" && -f "${ENV_LOCAL_JSON}" ]]; then
  SITE_KEY="$(node -e "
const fs = require('fs');
try {
  const data = JSON.parse(fs.readFileSync(process.argv[1], 'utf8'));
  if (typeof data.RECAPTCHA_SITE_KEY === 'string') {
    process.stdout.write(data.RECAPTCHA_SITE_KEY.trim());
  }
} catch {}
" "${ENV_LOCAL_JSON}")"
fi

if [[ -z "${SITE_KEY}" ]]; then
  echo "Error: RECAPTCHA_SITE_KEY が未設定のため Web ビルドを中止しました。" >&2
  echo "環境変数 RECAPTCHA_SITE_KEY または .env.release に RECAPTCHA_SITE_KEY=<key> を設定してください。" >&2
  exit 1
fi
echo "==> RECAPTCHA_SITE_KEY: 設定済み"

cd "${PROJECT_ROOT}"

# Compute target version/build before touching any files.
CURRENT_LINE="$(grep -E '^version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+' "${PUBSPEC}")"
CURRENT_FULL="${CURRENT_LINE#version:}"
CURRENT_FULL="${CURRENT_FULL//[[:space:]]/}"
CURRENT_NAME="${CURRENT_FULL%%+*}"
CURRENT_BUILD="${CURRENT_FULL##*+}"

NEW_NAME="${VERSION_OVERRIDE:-${CURRENT_NAME}}"
NEW_BUILD=$((CURRENT_BUILD + 1))

FORCE_ARGS=()
if [[ "${FORCE}" == "true" ]]; then
  FORCE_ARGS+=(--force)
fi

DOWNLOAD_URL_ARGS=()
if [[ -n "${DOWNLOAD_URL}" ]]; then
  DOWNLOAD_URL_ARGS+=(--download-url "${DOWNLOAD_URL}")
fi

# Preflight: validate app_config/android (including downloadUrl presence) BEFORE
# confirmation, pubspec bump, or Hosting deploy so a missing URL stops cleanly.
echo "==> Preflight: checking app_config/android and app_config/web (dry-run)..."
node "${PROJECT_ROOT}/functions/scripts/set_app_version.mjs" \
  --platform both \
  --build "${NEW_BUILD}" \
  --notes "${NOTES}" \
  "${DOWNLOAD_URL_ARGS[@]}" \
  "${FORCE_ARGS[@]}"

if [[ "${FORCE}" == "true" ]]; then
  echo "警告: --force が指定されています。強制アップデートになります（古いバージョンでは利用できなくなります）。"
  read -r -p "強制アップデートとして続行しますか？ [y/N]: " CONFIRM
  if [[ ! "${CONFIRM}" =~ ^[yY]$ ]]; then
    echo "中止しました。"
    exit 1
  fi
fi

# a. Bump pubspec.yaml build_number by +1 (auto-restored if analyze/test fails).
PUBSPEC_BACKUP="$(mktemp)"
cp "${PUBSPEC}" "${PUBSPEC_BACKUP}"
RESTORE_PUBSPEC=true
cleanup() {
  if [[ "${RESTORE_PUBSPEC}" == "true" && -f "${PUBSPEC_BACKUP}" ]]; then
    cp "${PUBSPEC_BACKUP}" "${PUBSPEC}"
    echo "pubspec.yaml を元に戻しました。" >&2
  fi
  rm -f "${PUBSPEC_BACKUP}"
}
trap cleanup EXIT

node -e "
const fs = require('fs');
const path = process.argv[1];
const next = process.argv[2];
const src = fs.readFileSync(path, 'utf8');
const updated = src.replace(/^version:\s*\S+/m, 'version: ' + next);
if (src === updated) process.exit(1);
fs.writeFileSync(path, updated, 'utf8');
" "${PUBSPEC}" "${NEW_NAME}+${NEW_BUILD}"

echo "==> Bumped pubspec.yaml: ${CURRENT_NAME}+${CURRENT_BUILD} -> ${NEW_NAME}+${NEW_BUILD}"

# b. Static analysis & unit tests (abort and restore pubspec.yaml on failure).
echo "==> Running flutter analyze..."
"${FLUTTER_BIN}" analyze --no-fatal-infos

echo "==> Running flutter test..."
"${FLUTTER_BIN}" test

# Past verification — keep bumped pubspec.yaml even if later deploy fails.
RESTORE_PUBSPEC=false

# c. Build & deploy Flutter Web (with App Check RECAPTCHA_SITE_KEY), then update app_config/web.
echo "==> Building Flutter Web (APP_BUILD=${NEW_BUILD}, RECAPTCHA_SITE_KEY=設定済み)..."
"${FLUTTER_BIN}" build web --release \
  --dart-define="APP_BUILD=${NEW_BUILD}" \
  --dart-define="RECAPTCHA_SITE_KEY=${SITE_KEY}"

echo "==> Deploying Firebase Hosting..."
firebase deploy --only hosting

echo "==> Updating Firestore app_config/web..."
node "${PROJECT_ROOT}/functions/scripts/set_app_version.mjs" \
  --platform web \
  --build "${NEW_BUILD}" \
  --notes "${NOTES}" \
  "${FORCE_ARGS[@]}" \
  --apply

# d. Build & distribute Android APK, then update app_config/android.
echo "==> Building Android APK (APP_BUILD=${NEW_BUILD})..."
"${FLUTTER_BIN}" build apk --release --dart-define="APP_BUILD=${NEW_BUILD}"

echo "==> Distributing APK via Firebase App Distribution..."
firebase appdistribution:distribute \
  "${PROJECT_ROOT}/build/app/outputs/flutter-apk/app-release.apk" \
  --app "${ANDROID_APP_ID}" \
  --groups "${GROUP}" \
  --release-notes "${NOTES}"

echo "==> Updating Firestore app_config/android..."
node "${PROJECT_ROOT}/functions/scripts/set_app_version.mjs" \
  --platform android \
  --build "${NEW_BUILD}" \
  --notes "${NOTES}" \
  "${DOWNLOAD_URL_ARGS[@]}" \
  "${FORCE_ARGS[@]}" \
  --apply

# f. Summary & manual git reminder (no auto-commit).
echo ""
echo "========================================"
echo "リリース完了"
echo "Version     : ${NEW_NAME}+${NEW_BUILD}"
echo "Hosting URL : ${HOSTING_URL}"
echo "----------------------------------------"
echo "git commit と tag（v${NEW_NAME}+${NEW_BUILD}）を作成してください。"
echo "========================================"
