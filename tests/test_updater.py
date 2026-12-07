import hashlib
from pathlib import Path
import tempfile
import unittest
import zipfile

from chat_relay import updater


def release(tag, digest='sha256:' + '0' * 64, **extra):
    name = f'ChatRelay-{tag.lstrip("v")}.zip'
    return {'tag_name': tag, 'assets': [
        {'name': 'notes.txt', 'browser_download_url': 'https://example.invalid/notes.txt'},
        {'name': name, 'browser_download_url': f'https://example.invalid/{name}', 'digest': digest}], **extra}


class UpdaterTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)

    def archive(self, entries):
        path = self.home / 'source.zip'
        with zipfile.ZipFile(path, 'w') as bundle:
            for name in entries:
                bundle.writestr(name, b'fixture')
        return path.as_uri(), hashlib.sha256(path.read_bytes()).hexdigest()

    def test_only_a_newer_published_release_with_a_digest_is_offered(self):
        self.assertEqual(('0.3.0', 'https://example.invalid/ChatRelay-0.3.0.zip', '0' * 64),
                         updater.newer_release(release('v0.3.0'), '0.2.0'))
        self.assertEqual('0.10.0', updater.newer_release(release('v0.10.0'), '0.9.1')[0])
        self.assertIsNone(updater.newer_release(release('v0.2.0'), '0.2.0'))
        self.assertIsNone(updater.newer_release(release('v0.1.1'), '0.2.0'))
        self.assertIsNone(updater.newer_release(release('v0.3.0', prerelease=True), '0.2.0'))
        self.assertIsNone(updater.newer_release({'tag_name': 'v0.3.0', 'assets': []}, '0.2.0'))
        with self.assertRaisesRegex(ValueError, 'SHA-256'):
            updater.newer_release(release('v0.3.0', digest=None), '0.2.0')
        with self.assertRaises(ValueError):
            updater.newer_release(release('latest'), '0.2.0')

    def test_prepare_verifies_and_unpacks_the_installer(self):
        url, digest = self.archive(['Install.ps1', 'Uninstall.ps1', 'ChatRelay/ChatRelay.exe'])
        installer = updater.prepare(self.home, '0.3.0', url, digest)
        self.assertEqual(self.home / 'updates' / 'ChatRelay-0.3.0' / 'Install.ps1', installer)
        updater.clean(self.home)
        self.assertFalse((self.home / 'updates').exists())

    def test_prepare_rejects_a_corrupt_or_unexpected_archive(self):
        url, digest = self.archive(['Install.ps1', 'ChatRelay/ChatRelay.exe'])
        with self.assertRaisesRegex(ValueError, 'SHA-256'):
            updater.prepare(self.home, '0.3.0', url, '1' * 64)
        self.assertEqual([], list((self.home / 'updates').iterdir()))
        url, digest = self.archive(['Install.ps1', 'ChatRelay/ChatRelay.exe', '../escape.txt'])
        with self.assertRaisesRegex(ValueError, 'outside'):
            updater.prepare(self.home, '0.3.0', url, digest)
        self.assertFalse((self.home / 'updates' / 'escape.txt').exists())
        url, digest = self.archive(['Install.ps1'])
        with self.assertRaisesRegex(ValueError, 'incomplete'):
            updater.prepare(self.home, '0.3.0', url, digest)


if __name__ == '__main__':
    unittest.main()
