#!/bin/bash
# Run from an isolated worktree after resolving the locked Flutter dependencies.
set -euo pipefail
cd "$(dirname "$0")/../.."
config=macos/Runner/Configs/Staging.local.xcconfig
plist=macos/Runner/Staging.local.plist

if [[ -e "$config" || -e "$plist" || -L "$config" || -L "$plist" ]]; then
  echo 'Remove stale staging Xcode inputs in this worktree before building.' >&2
  exit 1
fi
trap 'rm -f "$config" "$plist"' EXIT
cp macos/Runner/Info.plist "$plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleURLTypes:0:CFBundleURLSchemes:0 skilldeck-staging' "$plist"
cat > "$config" <<'CONFIG'
PRODUCT_NAME = SkillDeck Staging
PRODUCT_BUNDLE_IDENTIFIER = com.feiyuliu.skilldeck.staging
SKILLDECK_INFO_PLIST = Runner/Staging.local.plist
CONFIG

defines=(--dart-define=SKILLDECK_ENV=staging)
if [[ -n "${SKILLDECK_STAGING_AGENT_HOME:-}" ]]; then
  [[ "$SKILLDECK_STAGING_AGENT_HOME" == /* ]] || {
    echo 'SKILLDECK_STAGING_AGENT_HOME must be absolute.' >&2
    exit 1
  }
  defines+=("--dart-define=SKILLDECK_STAGING_AGENT_HOME=$SKILLDECK_STAGING_AGENT_HOME")
fi
if [[ -n "${SKILLDECK_STAGING_APP_DATA:-}" ]]; then
  [[ "$SKILLDECK_STAGING_APP_DATA" == /* ]] || {
    echo 'SKILLDECK_STAGING_APP_DATA must be absolute.' >&2
    exit 1
  }
  defines+=("--dart-define=SKILLDECK_STAGING_APP_DATA=$SKILLDECK_STAGING_APP_DATA")
fi
fvm flutter build macos --release --no-pub "${defines[@]}"
