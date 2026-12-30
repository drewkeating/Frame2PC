# Frame2PC

Hear your Steam Frame through the headphones plugged into your Windows PC.

The bridge sends the Frame's own sound (menus and standalone games) over the
network to [VoiceMeeter](https://vb-audio.com/Voicemeeter/). When VoiceMeeter is
not available, the Frame switches back to its speakers, and reconnects by itself
when it returns.

This is an unofficial community project, not made or endorsed by Valve or
VB-Audio.

## Requirements

- Steam Frame with Developer Mode on (for SSH) or access to its desktop terminal
- Windows PC with VoiceMeeter (tested with Standard) running
- Frame and PC able to reach each other over IPv4. The direct Steam wireless
  link is recommended.

No sudo and no changes to the SteamOS system partition are needed. Everything is
installed in your user's home folder.

## Quick start

1. On the Frame, turn on **Steam Settings > System > Developer Mode** and set a
   user password in the Developer settings.
2. Download this project (**Code > Download ZIP**, or `git clone`).
3. Start VoiceMeeter on the PC and turn **VBAN** on, so the installer can find
   it. You do not need to look up the PC's IP address.
4. Install with **one** of the two methods below.
5. The Windows installer asks which device your headphones are and sets up
   VoiceMeeter. Otherwise see [docs/voicemeeter.md](docs/voicemeeter.md).

### Install from Windows

Double-click `install-from-windows.bat`, or run it in PowerShell from the
project folder:

```powershell
.\install-from-windows.bat
```

It asks for your Frame password once, unless you use an SSH key. If `frame` does
not resolve, set `ssh_address` in `config/config.json`, or add
`-HostName steamos@FRAME_IP:22`.

### Install on the Frame

Copy the project folder to the Frame, then in a terminal there:

```bash
bash install-from-frame.sh
```

## Configuration

Settings are optional. To keep them in a file, copy
`config/config.example.json` to `config/config.json` before installing. Both installers use
it.

```json
{
  "steam_frame": {
    "ssh_address": "steamos@frame:22",
    "fallback_output": "Built-in speakers"
  },
  "voicemeeter": {
    "hardware_out": ""
  },
  "vban_server": {
    "pc_ip": "",
    "port": 6980,
    "stream_name": "SteamFrame"
  }
}
```

| Setting | Default | Meaning |
|---|---|---|
| `steam_frame.ssh_address` | `steamos@frame:22` | Frame SSH address as `user@host:port`, for the Windows installer |
| `steam_frame.fallback_output` | `Built-in speakers` | Frame output used when VoiceMeeter isn't available: `Built-in speakers`, a name from `pactl list short sinks`, or blank for the output in use at install time |
| `voicemeeter.hardware_out` | (asked) | Windows device for VoiceMeeter output A1; saved by the Windows installer |
| `vban_server.pc_ip` | (automatic) | Leave blank. See [Finding the PC](#finding-the-pc) |
| `vban_server.port` | `6980` | VBAN UDP port |
| `vban_server.stream_name` | `SteamFrame` | VBAN stream name, 1-16 letters, digits, `_` or `-` |

Command-line values override the file. To change settings later, run the
installer again.

## Finding the PC

The installer looks for VoiceMeeter on the direct Steam wireless link first. If
it is there, the bridge keeps finding it by itself, even if the PC's address
changes. If it is only on your home network, the installer saves that address;
run the installer again if it changes.

To choose an address yourself, set `pc_ip`, or pass it to the installer
(`-PcIp` on Windows, or as the argument of the shell scripts).

## Uninstall

```powershell
.\uninstall-from-windows.bat
```

```bash
bash uninstall-from-frame.sh   # on the Frame
```

Remove the incoming stream from VoiceMeeter yourself if you no longer need it.

## Documentation

- [VoiceMeeter setup](docs/voicemeeter.md)
- [Troubleshooting](docs/troubleshooting.md)
- [How it works](docs/how-it-works.md)

## Security

VBAN audio is **not encrypted**. Use it on a network you trust, and never expose
the VBAN port to the internet.

## License

Copyright (C) 2026 Frame2PC contributors. Released under the
[GNU General Public License, version 3](LICENSE) (GPL-3.0-only).
