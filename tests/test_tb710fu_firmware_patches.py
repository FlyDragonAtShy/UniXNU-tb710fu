"""Exercise firmware patch selection without downloading the firmware sources."""

import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import ci_firmware as firmware


class FirmwarePatchTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.directory = self.root / 'firmware/patches'
        self.directory.mkdir(parents=True)
        for item in (firmware.ROOT / 'firmware/patches').glob('*.patch'):
            (self.directory / item.name).write_bytes(item.read_bytes())

    def test_preflight_routes_by_checkout_and_variant(self):
        source = self.root / '.work/UniXNU'
        uefi = self.root / '.work/uefi-sheng'
        darwin = source / 'drivers/DarwinBoot'
        for flags in ([], ['--ufs'], ['--lzma']):
            with self.subTest(flags=flags), patch.object(firmware, 'ROOT', self.root), \
                    patch.object(sys, 'argv', ['ci_firmware.py', 'check-patches', *flags]), \
                    patch.object(firmware, 'check_revision'), \
                    patch.object(firmware, 'prepare_darwinboot', return_value=darwin) as prepare, \
                    patch.object(firmware, 'command') as command:
                firmware.main()
                groups = {}
                for call in command.call_args_list:
                    argv = call.args[0]
                    self.assertEqual(argv[:2], ['git', '-C'])
                    self.assertEqual(argv[3:6], ['apply', '--verbose', '--check'])
                    groups[argv[2]] = [p.name[:4] for p in argv[6:]]
                expected = {source: ['0003', '0005'], uefi: ['0001']}
                if '--lzma' in flags:
                    expected[darwin] = ['0002', '0004']
                    prepare.assert_called_once()
                else:
                    prepare.assert_not_called()
                self.assertEqual(groups, expected)

    def test_unrecognized_target_fails(self):
        (self.directory / '0006-other-unixnu-menu-tools.patch').touch()
        with self.assertRaisesRegex(SystemExit, 'Unrouted firmware patch'):
            firmware.firmware_patches(self.directory)

    def test_missing_patch_fails(self):
        (self.directory / '0005-unixnu-skip-second-menu.patch').unlink()
        with self.assertRaisesRegex(SystemExit, 'Missing unixnu.*0005'):
            firmware.firmware_patches(self.directory)

    def test_duplicate_fails(self):
        (self.directory / '0003-unixnu-duplicate.patch').touch()
        with self.assertRaisesRegex(SystemExit, 'Duplicate'):
            firmware.firmware_patches(self.directory)


if __name__ == '__main__':
    unittest.main()
