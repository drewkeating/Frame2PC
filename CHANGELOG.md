# Changelog

## 1.0.0

First release.

- Sends the Steam Frame's audio to VoiceMeeter on a Windows PC, falling back to
  the built-in speakers when VoiceMeeter is not available.
- Appears on the Frame as the **Stream to PC** output device.
- Audio can still be recorded on the Frame while connected. Echo cancellation is turned off while
  connected and restored afterwards.
- Finds the VoiceMeeter PC automatically; no IP address needed.
- Installers for Windows (over SSH) and for the Frame itself, which explain what
  they will do before changing anything.
- The Windows installer sets up VoiceMeeter's incoming stream, asks for your
  headphones and remembers the choice.
- Licensed under the GNU General Public License, version 3.
- Settings file (`config/config.json`), including the Frame's SSH address.
