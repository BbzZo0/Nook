#!/bin/bash
# Invoked from the repository root. Never evaluate local settings as code.
set -euo pipefail
id=$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)
if [[ -f .nook-bundle-id ]]; then
    [[ ! -L .nook-bundle-id ]] || exit 1
    id=$(cat .nook-bundle-id)
fi
[[ $id =~ ^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$ ]] || { echo "Invalid bundle identifier" >&2; exit 1; }
printf '%s\n' "$id"
