# Troubleshooting

Run these on the Frame (`ssh steamos@frame`).

```bash
systemctl --user status frame2pc.service
journalctl --user -u frame2pc.service -f
```

**No sound on the PC.** The log should say `Audio: Stream to PC`. If it
only says `Monitoring VoiceMeeter`, VoiceMeeter is not replying: check that it is
running with VBAN on and that Windows Firewall allows it. If you set `pc_ip`,
check it, or leave it blank.
Test the reply directly (the service uses the same port, so stop it first):

```bash
systemctl --user stop frame2pc.service
python3 ~/.local/bin/frame2pc.py --probe
systemctl --user start frame2pc.service
```

**Connected, but still silent.** Check that the incoming stream in VoiceMeeter
uses the Frame IP shown in the log, the same stream name and port, and is routed
to A1.

**An address changed.** A PC on the Steam wireless link is found again by itself.
If you use a fixed or home network address, run the installer again. If the
Frame's address changed, update it in VoiceMeeter.

**A game keeps using the speakers.** Restart the game.

**It stopped working after a SteamOS update.** The bridge depends on SteamOS
audio behavior (see [how-it-works.md](how-it-works.md)). Please open an issue
with the log output and your SteamOS version.
