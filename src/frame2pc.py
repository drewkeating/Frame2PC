#!/usr/bin/env python3
"""Steam Frame -> VoiceMeeter VBAN, with automatic speaker fallback."""
import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import signal
import socket
import struct
import subprocess
import time

CONFIG = Path.home() / '.config/frame2pc/config.json'
# Apps play into SINK, a real virtual sink whose monitor can be recorded
# (through @DEFAULT_MONITOR@). SENDER records that monitor for VBAN.
# The name has a space: pactl's short lists are tab-separated, so split on tabs.
SINK = 'Stream to PC'
SENDER = 'frame2pc-vban'
# SteamOS counts any recording (including our VBAN sender) as microphone use and then
# puts echo cancellation on the default output. On a virtual sink that stops the
# sink being recorded at all, so echo cancellation is off while we are connected.
AEC_SAVED = CONFIG.parent / 'saved-mic-filters.json'
# pc_ip 'auto' searches only the Frame's own wireless link to the PC. Searching
# other networks is left to the installer, so that the running service never
# sends audio to a stranger's machine on a shared Wi-Fi.
AUTO = 'auto'
STEAM_LINK = 'wlanap'
SEARCH_INTERVAL = 10
# Friendly value of fallback_output, and how to recognise that sink on a Frame.
BUILT_IN = 'Built-in speakers'
BUILT_IN_SINK = 'HiFi__Speaker__sink'
INTERVAL = 3
FAILURES = 3


def run(*args):
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=4)
        return p.stdout.strip() if p.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def sinks():
    return [line.split('\t')[1] for line in (run('pactl', 'list', 'short', 'sinks') or '').splitlines()
            if '\t' in line]


def unload_sinks():
    """Remove our virtual sink, including one left behind by a killed service."""
    for line in (run('pactl', 'list', 'short', 'modules') or '').splitlines():
        fields = line.split('\t')
        if len(fields) > 2 and fields[1] == 'module-null-sink' and f'sink_name="{SINK}"' in fields[2]:
            run('pactl', 'unload-module', fields[0])


def load_sink():
    return run('pactl', 'load-module', 'module-null-sink', f'sink_name="{SINK}"',
               'rate=48000', 'channels=2', 'channel_map=front-left,front-right',
               # Set every friendly-name field: Steam and KDE do not read the same one.
               'sink_properties="' + ' '.join(
                   f"{key}='{SINK}'"
                   for key in ('device.description', 'node.description', 'node.nick')) + '"') is not None


def link_sender():
    """Connect the sink's monitor to the sender ourselves.

    SteamOS's session manager drops the automatic connection ("defined target
    not found") while the sink is the default output.
    """
    for channel in ('FL', 'FR'):
        run('pw-link', f'{SINK}:monitor_{channel}', f'{SENDER}:send_{channel}')


def sender_linked():
    """True when both channels are connected from our sink to our sender."""
    source, linked = None, set()
    for line in (run('pw-link', '-l') or '').splitlines():
        if not line.startswith(' '):
            source = line.strip()
        elif '|->' in line:
            linked.add((source, line.split('|->')[1].strip()))
    return all((f'{SINK}:monitor_{c}', f'{SENDER}:send_{c}') in linked for c in ('FL', 'FR'))


def mic_filters(*args):
    return run('pw-metadata', '-n', 'steamos-filters', *args)


def parse_filter_value(listing, mic):
    match = re.search(rf"key:'{re.escape(mic)}' value:'(.*)' type:", listing or '')
    return match.group(1) if match else None


def disable_echo_cancel():
    mic = run('pactl', 'get-default-source')
    if not mic:
        return
    previous = parse_filter_value(mic_filters('0'), mic)
    try:
        noise = bool(json.loads(previous or '{}').get('ns', True))
    except (ValueError, AttributeError):
        noise = True
    # Keep the first saved value: a second call would only see our own.
    if not AEC_SAVED.exists():
        AEC_SAVED.parent.mkdir(parents=True, exist_ok=True)
        AEC_SAVED.write_text(json.dumps(dict(mic=mic, value=previous)), encoding='utf-8')
    mic_filters('0', mic, json.dumps(dict(aec=False, ns=noise)), 'Spa:String:JSON')


def restore_echo_cancel():
    try:
        saved = json.loads(AEC_SAVED.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return
    if saved['value'] is None:
        result = mic_filters('-d', '0', saved['mic'])
    else:
        result = mic_filters('0', saved['mic'], saved['value'], 'Spa:String:JSON')
    if result is not None:
        AEC_SAVED.unlink()


def route(pc):
    # Use the actual route source, not a hardcoded address from the original installation.
    result = run('ip', '-4', 'route', 'get', pc) or ''
    match = re.search(r'\bsrc\s+(\d+\.\d+\.\d+\.\d+)\b', result)
    return match.group(1) if match else None


def packet(counter):
    payload = bytearray(676)
    struct.pack_into('<7I', payload, 0, 2, 1, 0, 48000, 48000, 48000, 0)
    payload[48:53] = b'en-ca'
    payload[164:175] = b'Steam Frame'
    payload[228:233] = b'Valve'
    payload[292:300] = b'PipeWire'
    payload[356:361] = b'frame'
    return struct.pack('<4sBBBB16sI', b'VBAN', 0x60, 0, 0, 0,
                       b'VBAN Service', counter) + payload


def valid_reply(data, addr, pc, port):
    # Observed VoiceMeeter Standard replies use a zero counter even for nonzero requests.
    return (addr == (pc, port) and len(data) >= 28
            and data[:8] == b'VBAN\x60\x80\x00\x00'
            and b'voicemeeter' in data[28:].lower())


def parse_interfaces(listing):
    """(name, address) pairs from `ip -4 -o addr show`, without loopback."""
    found = re.findall(r'^\d+:\s+(\S+)\s+inet\s+(\d+\.\d+\.\d+\.\d+/\d+)', listing or '', re.M)
    return [(name, ipaddress.IPv4Interface(address)) for name, address in found if name != 'lo']


def interfaces():
    return parse_interfaces(run('ip', '-4', '-o', 'addr', 'show', 'up'))


def search_hosts(interface):
    # Never ping more than the 254 addresses around our own.
    network = interface.network
    if network.prefixlen < 24:
        network = ipaddress.IPv4Network(f'{interface.ip}/24', strict=False)
    return [str(host) for host in network.hosts() if host != interface.ip]


def search(interface, port, hosts=None):
    """Addresses on one network where VoiceMeeter answers."""
    hosts = search_hosts(interface) if hosts is None else hosts
    found = []
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind((str(interface.ip), 0))
            for host in hosts:
                try:
                    sock.sendto(packet(1), (host, port))
                except OSError:
                    pass
            end = time.monotonic() + 2
            while time.monotonic() < end:
                sock.settimeout(max(0.01, end - time.monotonic()))
                data, addr = sock.recvfrom(2048)
                if addr[0] in hosts and addr[0] not in found and valid_reply(data, addr, addr[0], port):
                    found.append(addr[0])
    except OSError:
        pass  # includes the timeout that ends the wait
    return found


def discover(port, steam_link=True):
    """Search the Steam wireless link, or (steam_link=False) all other networks."""
    found = []
    for name, interface in interfaces():
        if (name == STEAM_LINK) == steam_link:
            found += [pc for pc in search(interface, port) if pc not in found]
    return found


def probe(pc, source, port, counter):
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind((source, port))
            sock.sendto(packet(counter), (pc, port))
            end = time.monotonic() + 2
            while time.monotonic() < end:
                sock.settimeout(max(0.01, end - time.monotonic()))
                data, addr = sock.recvfrom(2048)
                if valid_reply(data, addr, pc, port):
                    return True
    except OSError:
        pass
    return False


def module_command(pc, port, stream):
    return ('load-module libpipewire-module-vban-send { '
            f'destination.ip = "{pc}" destination.port = {port} sess.name = "{stream}" '
            'audio.format = "S16LE" audio.rate = 48000 audio.channels = 2 '
            'audio.position = [ FL FR ] stream.props = { '
            f'node.name = "{SENDER}" node.autoconnect = false }} }}\n')


def validate(cfg):
    if cfg['pc_ip'] != AUTO:
        cfg['pc_ip'] = str(ipaddress.IPv4Address(cfg['pc_ip']))
    cfg['port'] = int(cfg.get('port', 6980))
    if not 1 <= cfg['port'] <= 65535:
        raise ValueError('Invalid UDP port')
    if not re.fullmatch(r'[A-Za-z0-9_-]{1,16}', cfg['stream']):
        raise ValueError('Stream name must be 1-16 letters, digits, underscores or hyphens')
    if not cfg['speakers'] or cfg['speakers'] in (SINK, SENDER, 'vban-sender'):
        raise ValueError('Choose the original local speaker sink, not a VBAN sink')
    return cfg


class Bridge:
    def __init__(self, cfg):
        self.cfg = cfg
        self.child = None
        self.master = None
        self.running = True
        self.active = False
        self.source = None
        self.counter = 0
        self.auto = cfg['pc_ip'] == AUTO
        self.pc = None if self.auto else cfg['pc_ip']

    def find_pc(self):
        found = discover(self.cfg['port'])
        if found:
            self.pc = found[0]
            self.log('Found VoiceMeeter at ' + self.pc)

    def log(self, message):
        print(message, flush=True)

    def signal_stop(self, *_):
        self.running = False

    def stop_sender(self):
        if self.active or run('pactl', 'get-default-sink') == SINK:
            if self.cfg['speakers'] in sinks():
                if run('pactl', 'set-default-sink', self.cfg['speakers']) is None:
                    self.log('Warning: could not select local speakers')
            self.log('Audio: local speakers')
        self.active = False
        if self.child is not None:
            if self.child.poll() is None:
                self.child.terminate()
                try:
                    self.child.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    self.child.kill()
                    self.child.wait()
            self.child = None
        if self.master is not None:
            os.close(self.master)
            self.master = None
        unload_sinks()
        restore_echo_cancel()

    def start_sender(self):
        import pty  # Linux only; packet helpers can be tested on Windows.
        unload_sinks()
        try:
            disable_echo_cancel()
            if not load_sink():
                self.log('Cannot create the virtual sink; will retry')
                return
            self.master, slave = pty.openpty()
            try:
                self.child = subprocess.Popen(['pw-cli'], stdin=slave,
                                              stdout=subprocess.DEVNULL,
                                              stderr=subprocess.DEVNULL)
            finally:
                os.close(slave)
            os.write(self.master, module_command(self.pc, self.cfg['port'],
                                                  self.cfg['stream']).encode())
            for _ in range(10):
                if not self.running or self.child.poll() is not None:
                    break
                link_sender()
                if SINK in sinks() and sender_linked():
                    if run('pactl', 'set-default-sink', SINK) is not None:
                        self.active = True
                        self.log('Audio: ' + SINK)
                        return
                    break
                time.sleep(0.5)
            self.log('VBAN sender did not become ready; will retry')
        except OSError as exc:
            self.log(f'Cannot start sender: {exc}')
        self.stop_sender()

    def loop(self):
        failures = 0
        self.log('Searching the Steam wireless link for VoiceMeeter' if self.auto
                 else 'Monitoring VoiceMeeter at ' + self.pc)
        # A previous interrupted session may have left the network sink as default.
        if run('pactl', 'get-default-sink') == SINK:
            self.stop_sender()
        restore_echo_cancel()
        try:
            while self.running:
                if self.pc is None:
                    self.find_pc()
                source = route(self.pc) if self.pc else None
                self.counter = (self.counter + 1) & 0xffffffff
                online = bool(source and probe(self.pc, source, self.cfg['port'], self.counter))
                if online:
                    failures = 0
                    if source != self.source:
                        self.log(f'Frame source IP: {source} (use this in VoiceMeeter)')
                        self.source = source
                        if self.child is not None:
                            self.stop_sender()
                    if self.child is not None and (self.child.poll() is not None or SINK not in sinks()
                                                   or not sender_linked()):
                        self.stop_sender()
                    if self.child is None and self.running:
                        self.start_sender()
                elif self.child is not None:
                    failures += 1
                    if failures >= FAILURES:
                        self.stop_sender()
                        failures = 0
                # In auto mode the PC may come back with a different address.
                if self.auto and not online and self.child is None:
                    self.pc = None
                # Responsive stop without continually probing.
                for _ in range((INTERVAL if self.pc else SEARCH_INTERVAL) * 10):
                    if not self.running:
                        break
                    time.sleep(0.1)
        finally:
            self.stop_sender()


def read_config(path):
    """The service's settings from the user's config file, which is grouped by part."""
    data = json.loads(Path(path).read_text(encoding='utf-8-sig'))
    # steam_frame and voicemeeter are used by the installers on the PC.
    groups = ('steam_frame', 'voicemeeter', 'vban_server')
    if not isinstance(data, dict) or not all(isinstance(v, dict) for v in data.values()):
        raise ValueError('Config file must contain groups of settings; see config/config.example.json')
    unknown = set(data) - set(groups)
    server = dict(data.get('vban_server', {}))
    unknown |= {f'vban_server.{k}' for k in set(server) - {'pc_ip', 'port', 'stream_name'}}
    frame = data.get('steam_frame', {})
    unknown |= {f'steam_frame.{k}' for k in set(frame) - {'ssh_address', 'fallback_output'}}
    if unknown:
        raise ValueError('Unknown setting in config file: ' + ', '.join(sorted(unknown)))
    if 'stream_name' in server:
        server['stream'] = server.pop('stream_name')
    if 'fallback_output' in frame:
        server['speakers'] = frame['fallback_output']
    return server


def merge_settings(path, overrides):
    """Built-in defaults, then the user's config file, then command-line values."""
    settings = dict(pc_ip='', port=6980, stream='SteamFrame', speakers=BUILT_IN)
    sources = [overrides]
    if path:
        sources.insert(0, read_config(path))
    for source in sources:
        settings.update({k: v for k, v in source.items() if v not in (None, '')})
    return settings


def choose_pc(requested, port):
    """Decide what to save as pc_ip, and report where VoiceMeeter was found."""
    if requested not in ('', AUTO):
        source = route(requested)
        if not source:
            raise ValueError('No IPv4 route to PC; connect the Frame to the PC first')
        if search(ipaddress.IPv4Interface(source + '/32'), port, [requested]):
            print('VoiceMeeter replied at ' + requested)
        else:
            print(f'Warning: VoiceMeeter did not reply at {requested}. Check that it is '
                  'running with VBAN on, or leave pc_ip blank to search for it.')
        return requested, requested
    print('Looking for VoiceMeeter (about 10 seconds)...')
    found = discover(port)
    if found:
        print(f'Found VoiceMeeter at {found[0]} on the Steam wireless link.')
        return AUTO, found[0]
    others = [] if requested == AUTO else discover(port, steam_link=False)
    if len(others) == 1:
        print(f'Found VoiceMeeter at {others[0]} on your home network. Saving that address.')
        return others[0], others[0]
    if others:
        print('VoiceMeeter answered at several addresses: ' + ', '.join(others)
              + '. Run the installer again with the one you want.')
    else:
        print('VoiceMeeter not found. Start it with VBAN turned on; the bridge keeps '
              'searching the Steam wireless link.')
    return AUTO, None


def resolve_output(wanted, available):
    """The sink name for a fallback_output setting. Blank means the current output."""
    if not wanted:
        return run('pactl', 'get-default-sink')
    if wanted.lower() == BUILT_IN.lower():
        matches = [name for name in available if BUILT_IN_SINK in name]
        # SteamOS offers the speakers through a 'loopback' sink; prefer that one.
        matches.sort(key=lambda name: not name.startswith('alsa_loopback'))
        return matches[0] if matches else None
    return wanted


def configure(settings):
    available = sinks()
    current = resolve_output(settings['speakers'], available)
    if current not in available:
        raise ValueError('Fallback output not found; check pactl list short sinks')
    cfg = validate(dict(settings, pc_ip=settings['pc_ip'] or AUTO, speakers=current))
    cfg['pc_ip'], pc = choose_pc(settings['pc_ip'] and cfg['pc_ip'], cfg['port'])
    source = route(pc) if pc else next(
        (str(i.ip) for name, i in interfaces() if name == STEAM_LINK), None)
    CONFIG.parent.mkdir(parents=True, exist_ok=True)
    CONFIG.write_text(json.dumps(cfg, indent=2) + '\n', encoding='utf-8')
    print(f"\nPC address setting: {cfg['pc_ip']}\nLocal speakers: {current}\n"
          "\nIn VoiceMeeter's incoming VBAN stream, enter:\n"
          f"  Stream Name     : {cfg['stream']}\n"
          f"  IP Address From : {source or 'see the service log once connected'}\n"
          f"  Port            : {cfg['port']}")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--configure', action='store_true', help='Write the installed configuration')
    p.add_argument('--config', metavar='FILE', help='Settings file read by --configure')
    p.add_argument('--pc-ip')
    p.add_argument('--port', type=int)
    p.add_argument('--stream')
    p.add_argument('--speaker')
    p.add_argument('--restore', action='store_true', help='Undo temporary audio changes and exit')
    p.add_argument('--probe', action='store_true', help='Test VoiceMeeter without starting audio')
    args = p.parse_args()
    try:
        if args.restore:
            unload_sinks()
            restore_echo_cancel()
            return 0
        if args.configure:
            configure(merge_settings(args.config, dict(pc_ip=args.pc_ip, port=args.port,
                                                       stream=args.stream, speakers=args.speaker)))
            return 0
        cfg = validate(json.loads(CONFIG.read_text(encoding='utf-8')))
        if args.probe:
            pc = cfg['pc_ip']
            if pc == AUTO:
                pc = next(iter(discover(cfg['port'])), None)
            source = route(pc) if pc else None
            success = bool(source and probe(pc, source, cfg['port'], 1))
            print(f'VoiceMeeter replied at {pc}' if success else 'No VoiceMeeter reply')
            return 0 if success else 1
        bridge = Bridge(cfg)
        signal.signal(signal.SIGTERM, bridge.signal_stop)
        signal.signal(signal.SIGINT, bridge.signal_stop)
        bridge.loop()
        return 0
    except (OSError, ValueError, KeyError) as exc:
        print(f'Configuration error: {exc}', flush=True)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
