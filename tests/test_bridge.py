import importlib.util
import json
import struct
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location('bridge', Path(__file__).resolve().parent.parent / 'src/frame2pc.py')
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


class BridgeTests(unittest.TestCase):
    def test_packet(self):
        p = bridge.packet(100)
        self.assertEqual(len(p), 704)
        self.assertEqual(p[:8], b'VBAN\x60\x00\x00\x00')
        self.assertEqual(struct.unpack_from('<I', p, 24)[0], 100)
        self.assertEqual(p[28 + 164:28 + 175], b'Steam Frame')

    def test_reply(self):
        p = bytearray(bridge.packet(0))
        p[5] = 0x80
        p[320:331] = b'Voicemeeter'
        self.assertTrue(bridge.valid_reply(p, ('192.0.2.3', 6980), '192.0.2.3', 6980))
        self.assertFalse(bridge.valid_reply(p, ('192.0.2.4', 6980), '192.0.2.3', 6980))
        p[5] = 0
        self.assertFalse(bridge.valid_reply(p, ('192.0.2.3', 6980), '192.0.2.3', 6980))

    def test_config(self):
        cfg = bridge.validate(dict(pc_ip='192.0.2.3', port=6980, stream='SteamFrame', speakers='local'))
        self.assertEqual(cfg['port'], 6980)
        with self.assertRaises(ValueError):
            bridge.validate(dict(pc_ip='not-ip', stream='SteamFrame', speakers='local'))
        with self.assertRaises(ValueError):
            bridge.validate(dict(pc_ip='192.0.2.3', stream='bad"name', speakers='local'))

    def test_command(self):
        command = bridge.module_command('192.0.2.3', 6980, 'SteamFrame')
        self.assertIn('node.name = "frame2pc-vban"', command)
        self.assertIn('node.autoconnect = false', command)
        self.assertIn('destination.ip = "192.0.2.3"', command)
        self.assertTrue(command.endswith('\n'))

    def test_filter_value(self):
        listing = ('Found "steamos-filters" metadata 74\n'
                   "update: id:0 key:'mic.a' value:'{\"aec\":true}' type:'Spa:String:JSON'\n")
        self.assertEqual(bridge.parse_filter_value(listing, 'mic.a'), '{"aec":true}')
        self.assertIsNone(bridge.parse_filter_value(listing, 'mic.b'))

    def test_settings_precedence(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, 'config.json')
            path.write_text(json.dumps(dict(
                steam_frame=dict(ssh_address='steamos@frame:22', fallback_output='my.sink'),
                voicemeeter=dict(hardware_out='x'),
                vban_server=dict(pc_ip='192.0.2.3', port=7000, stream_name=''))))
            merged = bridge.merge_settings(path, dict(pc_ip=None, port=7001))
            self.assertEqual(merged, dict(pc_ip='192.0.2.3', port=7001,
                                          stream='SteamFrame', speakers='my.sink'))
            path.write_text(json.dumps(dict(vban_server=dict(pcip='192.0.2.3'))))
            with self.assertRaises(ValueError):
                bridge.merge_settings(path, {})
        self.assertEqual(bridge.merge_settings(None, {})['pc_ip'], '')

    def test_auto_address(self):
        cfg = bridge.validate(dict(pc_ip='auto', stream='SteamFrame', speakers='local'))
        self.assertEqual(cfg['pc_ip'], 'auto')

    def test_search_range(self):
        listing = ('1: lo    inet 127.0.0.1/8 scope host lo\n'
                   '3: wlanap    inet 192.0.2.1/24 brd 192.0.2.255 scope global wlanap\n'
                   '4: wlan0    inet 10.1.2.3/16 brd 10.1.255.255 scope global wlan0\n')
        found = bridge.parse_interfaces(listing)
        self.assertEqual([name for name, _ in found], ['wlanap', 'wlan0'])
        hosts = bridge.search_hosts(found[0][1])
        self.assertEqual(len(hosts), 253)
        self.assertNotIn('192.0.2.1', hosts)
        self.assertEqual(len(bridge.search_hosts(found[1][1])), 253)

    def test_built_in_speakers(self):
        sinks = ['alsa_output.HiFi__Speaker__sink', 'alsa_loopback_device.HiFi__Speaker__sink', 'other']
        self.assertEqual(bridge.resolve_output('built-in Speakers', sinks), sinks[1])
        self.assertEqual(bridge.resolve_output('other', sinks), 'other')
        self.assertIsNone(bridge.resolve_output('Built-in speakers', ['other']))

    def test_name_with_space(self):
        listings = {
            'sinks': '1\tStream to PC\tPipeWire\ts16le\n2\tother\tPipeWire\ts16le\n',
            'modules': '7\tmodule-null-sink\tsink_name="Stream to PC" rate=48000\t\n'
                       '8\tmodule-null-sink\tsink_name=other\t\n',
        }
        unloaded = []

        def fake(*args):
            if args[1] == 'unload-module':
                unloaded.append(args[2])
                return ''
            return listings[args[3]]

        original, bridge.run = bridge.run, fake
        try:
            self.assertEqual(bridge.sinks(), ['Stream to PC', 'other'])
            bridge.unload_sinks()
        finally:
            bridge.run = original
        self.assertEqual(unloaded, ['7'])

    def test_shipped_example(self):
        example = Path(__file__).resolve().parent.parent / 'config/config.example.json'
        merged = bridge.merge_settings(example, dict(pc_ip='192.0.2.3'))
        self.assertEqual(merged['port'], 6980)


if __name__ == '__main__':
    unittest.main()
