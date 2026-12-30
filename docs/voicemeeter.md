# VoiceMeeter setup (Windows PC)

## Automatic

`install-from-windows.bat`, run on the VoiceMeeter PC while VoiceMeeter is open,
turns VBAN on, asks which device your headphones are (output A1), and adds the
incoming stream for you. Your choice is saved as `hardware_out` in `config/config.json` and
offered as the default next time, if the device is available. It changes only a stream
with the same name, or an unused one. For a new stream it also sends that input
to your headphones (A1). Add `-SkipVoiceMeeter` to leave VoiceMeeter alone.

If you installed on the Frame, run this on the VoiceMeeter PC with
the "IP Address From" value the installer printed:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\configure-voicemeeter.ps1 -FrameIp FRAME_IP
```

If you set things up this way, choose your headphones yourself (step 1 below). If you use a `port`
other than 6980, also set it as the UDP Port in VoiceMeeter's VBAN window.

## By hand

1. Install [VoiceMeeter](https://vb-audio.com/Voicemeeter/), reboot if asked, and
   choose your headphones as Hardware Out **A1** (try WDM). Keep it running.
2. Click **VBAN**, turn it on, and add under **Incoming Streams**:

   | Field | Value |
   |---|---|
   | On | Enabled |
   | Stream Name | `SteamFrame` (or your `stream_name` setting) |
   | IP Address From | The "IP Address From" value printed by the installer |
   | Port | `6980` (or your `port` setting) |
   | Destination | An unused input |
   | Net Quality | Optimal to start with |

3. Route that input to **A**, not **B**.
4. In VoiceMeeter's menu, turn on **Run on Windows Startup**, **System Tray** and
   **Auto Restart Audio Engine**.
5. If Windows shows a firewall prompt for VoiceMeeter, allow it on your private
   network only.

## PC VR

Set the SteamVR audio output to **System Default**, turn SteamVR audio mirroring
off, and use your headphones (or VoiceMeeter Input routed only to A1) as the
Windows playback device. Do not route VoiceMeeter back to Steam Streaming
Speakers while the bridge is active: it can create a feedback loop.
