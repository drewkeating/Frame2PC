#!/usr/bin/env bash
# Install on the Steam Frame itself. Run as the normal user, no sudo.
set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: bash install-from-frame.sh [PC_IPV4] [options]
       bash uninstall-from-frame.sh

  PC_IPV4          address of the VoiceMeeter PC; normally left out, because
                   the installer finds it
  --port N         VBAN UDP port (default 6980)
  --stream NAME    VBAN stream name (default SteamFrame)
  --speaker SINK   output to fall back to (default: built-in speakers)
  --config FILE    settings file (default: config/config.json in the project)

Values given here override the settings file.
USAGE
}

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
pc='' config=''
args=()
while (($#)); do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --config) config=${2:?--config needs a file}; shift 2 ;;
        --port|--stream|--speaker) args+=("$1" "${2:?$1 needs a value}"); shift 2 ;;
        -*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) pc=$1; shift ;;
    esac
done
if [[ -z $config && -f $root/config/config.json ]]; then
    config=$root/config/config.json
fi

if [[ $EUID == 0 ]]; then
    echo 'Run as the regular SteamOS user, not root.' >&2
    exit 1
fi
echo 'Checking the Frame...'
for cmd in python3 pactl pw-cli pw-link pw-metadata ip systemctl; do
    command -v "$cmd" >/dev/null || { echo "Missing required command: $cmd" >&2; exit 1; }
done
if ! find /usr/lib -name libpipewire-module-vban-send.so -print -quit 2>/dev/null | grep -q .; then
    echo 'PipeWire VBAN sender module is not installed.' >&2
    exit 1
fi
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
if systemctl --user is-active --quiet frame-audio.service || systemctl --user is-enabled --quiet frame-audio.service; then
    echo 'An older frame-audio.service is installed. Remove it first:' >&2
    echo '  systemctl --user disable --now frame-audio.service' >&2
    exit 1
fi

[[ -z $pc ]] || args+=(--pc-ip "$pc")
[[ -z $config ]] || args+=(--config "$config")

# Over SSH from another computer, that installer has already said all this.
if [[ -t 0 ]]; then
    cat <<'INTRO'

============================================================
  Frame2PC
  Hear your Steam Frame through your Windows PC headphones.
============================================================

This installer will install a small service on this Frame. No sudo is needed.
While connected, the service turns off microphone echo cancellation.

Before you continue:
  - VoiceMeeter is running on your Windows PC with VBAN turned on.
  - This Frame is connected to that PC.
INTRO
    read -rp $'\nPress Enter to continue, or Ctrl+C to cancel: ' _
fi

# A running bridge owns the default output, so stop it before detecting speakers.
# If the new settings are rejected, start the old one again.
service=frame2pc.service
was_active=0
if systemctl --user is-active --quiet "$service"; then
    was_active=1
    echo 'Stopping the running bridge...'
    systemctl --user stop "$service"
fi
echo 'Configuring...'
# -u: show each message as it happens, even without a terminal.
if ! python3 -u "$root/src/frame2pc.py" --configure ${args[@]+"${args[@]}"}; then
    ((was_active)) && systemctl --user start "$service"
    exit 1
fi

echo 'Installing the service...'
install -d "$HOME/.local/bin" "$HOME/.config/systemd/user"
install -m 755 "$root/src/frame2pc.py" "$HOME/.local/bin/frame2pc.py"
install -m 644 "$root/systemd/$service" "$HOME/.config/systemd/user/$service"
systemctl --user daemon-reload
systemctl --user enable "$service"
systemctl --user start "$service"
echo
echo 'Installed. VoiceMeeter needs an incoming stream with the values above;'
echo 'the Windows installer adds it for you. See docs/voicemeeter.md.'
echo "Logs: journalctl --user -u $service -f"
