#!/bin/bash
set -euo pipefail

[[ "${CONFIGURATION:-}" == Release ]] || exit 0

config="$PROJECT_DIR/Runner/Configs/Staging.local.xcconfig"
plist="$PROJECT_DIR/Runner/Staging.local.plist"

if [[ ! -e "$config" && ! -L "$config" && ! -e "$plist" && ! -L "$plist" ]]; then
  exit 0
fi

# DART_DEFINES is a comma-separated list of base64 entries, one per define.
staging_define="$(printf '%s' 'SKILLDECK_ENV=staging' | /usr/bin/base64)"
if [[ ",${DART_DEFINES:-}," == *",$staging_define,"* &&
      "${PRODUCT_BUNDLE_IDENTIFIER:-}" == com.feiyuliu.skilldeck.staging &&
      "${INFOPLIST_FILE:-}" == Runner/Staging.local.plist &&
      -f "$config" && -f "$plist" ]]; then
  exit 0
fi

echo 'error: Staging.local.xcconfig or Staging.local.plist is present. Remove both staging inputs before building the production Release.' >&2
exit 1
