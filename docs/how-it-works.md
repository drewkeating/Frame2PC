# How it works

With `pc_ip` blank, the service sends that request to each address on the Frame's
wireless link to the PC (`wlanap`) until VoiceMeeter answers. It does not search
other networks while running, so audio is never sent to an unknown machine on a
shared Wi-Fi; only the installer searches those, and reports what it saves.

A user service on the Frame probes VoiceMeeter every few seconds using VBAN's
identification request. While VoiceMeeter replies:

1. It creates a virtual output, **Stream to PC**, and makes it the default.
   Its monitor can still be recorded on the Frame.
2. It loads PipeWire's VBAN sender and links the monitor to it. Audio is sent as
   48 kHz stereo 16-bit PCM.

After three missed replies it restores the speakers and removes both.

## SteamOS workarounds

- SteamOS treats any recording as microphone use and attaches echo cancellation
  to the default output. On a virtual output that stops it being recorded. The
  bridge turns echo cancellation off while connected and restores the previous
  setting afterwards. Noise suppression is not changed. Your sound is on the PC's
  headphones then, so the Frame's speakers cannot echo into its microphone.
- The session manager drops the sender's automatic connection to the default
  virtual output, so the bridge links the ports itself with `pw-link`.

Verified with PipeWire 1.6.8.

## Project layout

| Path | Contents |
|---|---|
| `config/` | Example settings, and your own `config.json` |
| `src/` | The bridge service |
| `systemd/` | User service unit |
| `tests/` | Unit tests: `python3 tests/test_bridge.py` |
| `docs/` | Guides |
| `scripts/` | Install and uninstall scripts |
| `install-from-*`, `uninstall-from-*` | Launchers for those scripts |

References: [VBAN protocol](https://vb-audio.com/Voicemeeter/VBANProtocol_Specifications.pdf),
[PipeWire VBAN sender](https://docs.pipewire.org/page_module_vban_send.html).
