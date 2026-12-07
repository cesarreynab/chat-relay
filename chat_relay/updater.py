"""Find, download and verify newer releases of Chat Relay on GitHub."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import urllib.request
import zipfile

from . import __version__
from .common import SHA256, confined, file_sha, staged_file


REPOSITORY = 'cesarreynab/chat-relay'
LATEST = f'https://api.github.com/repos/{REPOSITORY}/releases/latest'
VERSION = re.compile(r'v?(\d+)\.(\d+)\.(\d+)')
FIRST_CHECK_SECONDS = 120
CHECK_SECONDS = 6 * 3600
UPDATES = 'updates'
FAILURES = (OSError, ValueError, KeyError, TypeError, zipfile.BadZipFile)


def parse_version(text):
    match = VERSION.fullmatch(str(text).strip())
    if not match:
        raise ValueError(f'Invalid version: {text}')
    return tuple(map(int, match.groups()))


def supported():
    """Only the installed executable updates itself; a source checkout is managed with git."""
    return bool(getattr(sys, 'frozen', False)) and os.name == 'nt'


def fetch(url, timeout=30):
    request = urllib.request.Request(url, headers={
        'Accept': 'application/vnd.github+json', 'User-Agent': f'ChatRelay/{__version__}'})
    return urllib.request.urlopen(request, timeout=timeout)


def latest_release():
    with fetch(LATEST) as response:
        return json.load(response)


def newer_release(release, current=__version__):
    """(version, download URL, SHA-256) of the release's archive if it is newer than this copy."""
    if release.get('draft') or release.get('prerelease'):
        return None
    version = parse_version(release['tag_name'])
    if version <= parse_version(current):
        return None
    text = '.'.join(map(str, version))
    for asset in release.get('assets', []):
        if asset.get('name') == f'ChatRelay-{text}.zip':
            algorithm, _, digest = (asset.get('digest') or '').partition(':')
            if algorithm != 'sha256' or not SHA256.fullmatch(digest):
                raise ValueError(f'The {text} release archive has no SHA-256 digest.')
            return text, asset['browser_download_url'], digest
    return None


def prepare(home, version, url, digest):
    """Download and unpack a release; return its installer once the archive is verified."""
    folder = home / UPDATES
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True, exist_ok=True)
    archive = folder / f'ChatRelay-{version}.zip'
    with staged_file(archive) as stage:
        with fetch(url, timeout=300) as response, stage.open('wb') as dest:
            shutil.copyfileobj(response, dest)
        if file_sha(stage) != digest:
            raise ValueError('The downloaded update does not match its SHA-256 digest.')
        os.replace(stage, archive)
    target = folder / f'ChatRelay-{version}'
    with zipfile.ZipFile(archive) as bundle:
        for name in bundle.namelist():
            confined(target, target / name)
        bundle.extractall(target)
    installer = target / 'Install.ps1'
    if not installer.is_file() or not (target / 'ChatRelay' / 'ChatRelay.exe').is_file():
        raise ValueError('The update archive is incomplete.')
    return installer


def launch(installer):
    """Run the release's installer on its own; it asks this process to quit, then restarts it."""
    subprocess.Popen(
        ['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
         '-File', str(installer), '-Background'],
        cwd=installer.parent, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        creationflags=subprocess.CREATE_NO_WINDOW | subprocess.CREATE_NEW_PROCESS_GROUP)


def clean(home):
    shutil.rmtree(Path(home) / UPDATES, ignore_errors=True)
