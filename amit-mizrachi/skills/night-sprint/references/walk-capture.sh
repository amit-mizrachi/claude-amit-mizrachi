#!/usr/bin/env bash
# Record a test walk on the app in any dev env: screenshots + one video + gallery.html, ready to
# publish as an Artifact.
#
#   bash <WS>/walk-capture.sh <base-url> <out-dir> <steps.json> [title]
#
# <base-url> is whatever the dev env serves: a cloud box link (https://<id>-dev.shapes.services), a
# local stack (http://localhost:...), a preview URL. Steps format: see walk-capture.mjs.
#
# Cloud box links only: it loads the Cloudflare Access service token the box browser uses (AWS SM
# shapes-machina/internal/box-browser-access, eu-west-1) into this process only - never printed, never
# written to disk.
# Login password: WALK_LOGIN_PASSWORD from the environment. When it is unset, the steps have a
# "login" step and the URL is a cloud box, it reads the seeded preview password from shapes-platform's
# .github/workflows/preview-deploy.yml (a committed test value), from PLATFORM_TREE when set, else
# from GitHub. Playwright is installed once into a cache dir.
set -euo pipefail
BASE="${1:?base url}"; OUT="${2:?out dir}"; STEPS="${3:?steps.json}"; TITLE="${4:-Sprint test walk}"
HERE="$(cd "$(dirname "$0")" && pwd)"
PW_VERSION="1.62.0"
NIGHT_SPRINT_CACHE="${NIGHT_SPRINT_CACHE:-$HOME/.cache/night-sprint}"
BOX_ACCESS_SECRET_ID="${BOX_ACCESS_SECRET_ID:-shapes-machina/internal/box-browser-access}"
# shapes-readonly cannot read secret values; shapes-admin-session is the profile that reads dev secrets.
BOX_AWS_PROFILE="${BOX_AWS_PROFILE:-shapes-admin-session}"
PLATFORM_TREE="${PLATFORM_TREE:-}"
CACHE="$NIGHT_SPRINT_CACHE/walk-capture-$PW_VERSION"

if [ ! -d "$CACHE/node_modules/playwright" ]; then
  mkdir -p "$CACHE"
  npm install --prefix "$CACHE" --silent --no-audit --no-fund "playwright@$PW_VERSION" >/dev/null
fi
# Downloads the headless browser only when this Playwright version's build is missing.
"$CACHE/node_modules/.bin/playwright" install chromium-headless-shell >/dev/null 2>&1 || \
  "$CACHE/node_modules/.bin/playwright" install chromium >/dev/null

IS_BOX=0
case "$BASE" in https://*-dev.shapes.services*) IS_BOX=1 ;; esac

if [ "$IS_BOX" = 1 ] && [ -z "${BOX_ACCESS_CLIENT_ID:-}" ]; then
  TOKEN="$(AWS_PROFILE="$BOX_AWS_PROFILE" aws secretsmanager get-secret-value --region eu-west-1 \
    --secret-id "$BOX_ACCESS_SECRET_ID" --query SecretString --output text 2>/dev/null)" || {
    echo "walk-capture: cannot read the box Access token $BOX_ACCESS_SECRET_ID with AWS profile $BOX_AWS_PROFILE." >&2
    echo "  Set BOX_AWS_PROFILE to a profile that can read it, or BOX_ACCESS_CLIENT_ID + BOX_ACCESS_CLIENT_SECRET." >&2
    echo "  Record it as a manual step, and walk the box with cloud_box_browser screenshots instead." >&2
    exit 3; }
  BOX_ACCESS_CLIENT_ID="$(jq -r .clientId <<<"$TOKEN")"
  BOX_ACCESS_CLIENT_SECRET="$(jq -r .clientSecret <<<"$TOKEN")"
  unset TOKEN
  export BOX_ACCESS_CLIENT_ID BOX_ACCESS_CLIENT_SECRET
fi

if [ -z "${WALK_LOGIN_PASSWORD:-}" ] && [ "$IS_BOX" = 1 ] && grep -q '"login"' "$STEPS"; then
  WF=".github/workflows/preview-deploy.yml"
  if [ -n "$PLATFORM_TREE" ] && [ -f "$PLATFORM_TREE/$WF" ]; then
    SRC="$(cat "$PLATFORM_TREE/$WF")"
  else
    SRC="$(gh api "repos/dreamteamapp/shapes-platform/contents/$WF" --jq .content | base64 -d)"
  fi
  WALK_LOGIN_PASSWORD="$(sed -nE 's/^ *PREVIEW_LOGIN_PASSWORD: *"?([^"]*)"? *$/\1/p' <<<"$SRC" | head -1)"
  export WALK_LOGIN_PASSWORD
fi

# Absolute BEFORE the cd below: a relative <out-dir> or <steps.json> is the caller's.
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
STEPS="$(cd "$(dirname "$STEPS")" && pwd)/$(basename "$STEPS")"
cp "$HERE/walk-capture.mjs" "$CACHE/walk-capture.mjs"
cd "$CACHE"
WALK_CAPTURE_TITLE="$TITLE" node "$CACHE/walk-capture.mjs" "$BASE" "$OUT" "$STEPS"
