#!/bin/bash
# Standalone signed update. package.sh --with-update builds both formats together.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo "Usage: $0" >&2; exit 2; }
exec Scripts/package.sh --update-only
