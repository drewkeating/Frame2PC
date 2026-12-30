#!/usr/bin/env bash
# Remove the bridge from the Steam Frame.
set -euo pipefail
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
service=frame2pc.service
program=$HOME/.local/bin/frame2pc.py
if [[ -t 0 ]]; then
    echo 'This removes Frame2PC from this Frame.'
    read -rp 'Press Enter to continue, or Ctrl+C to cancel: ' _
fi
echo 'Removing the audio bridge...'
systemctl --user disable --now "$service" 2>/dev/null || true
# Covers a bridge that was killed before it could tidy up.
if [[ -f $program ]]; then
    python3 "$program" --restore || true
fi
rm -f -- "$HOME/.config/systemd/user/$service" "$program" \
    "$HOME/.config/frame2pc/config.json" \
    "$HOME/.config/frame2pc/saved-mic-filters.json"
rmdir -- "$HOME/.config/frame2pc" 2>/dev/null || true
systemctl --user daemon-reload
echo 'Audio bridge removed.'
