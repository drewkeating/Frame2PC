#!/usr/bin/env bash
# Install (or remove with --uninstall) while logged in on the Steam Frame.
set -euo pipefail
scripts=$(cd -- "$(dirname -- "$0")/scripts" && pwd)
if [[ ${1:-} == --uninstall ]]; then
    exec bash "$scripts/uninstall-from-frame.sh"
fi
exec bash "$scripts/install-from-frame.sh" "$@"
