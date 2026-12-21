#!/usr/bin/env python3
"""Commit verified release checksums directly to the Homebrew tap."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import urllib.error
import urllib.request

from release import CONFIG, metadata

TAP = 'https://api.github.com/repos/steipete/homebrew-tap/contents/'
CASK_URL = f'https://github.com/{CONFIG["repository"]}/releases/download/v#{{version}}/{CONFIG["app"]}-#{{version}}.zip'
MAX_ATTEMPTS = 3


def api(path, data=None):
    request = urllib.request.Request(
        TAP + path + ('?ref=main' if data is None else ''),
        headers={'Authorization': 'Bearer ' + os.environ['GH_TOKEN'],
                 'Accept': 'application/vnd.github+json', 'Content-Type': 'application/json'},
        data=json.dumps(data).encode() if data is not None else None,
        method='PUT' if data is not None else 'GET')
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.load(response)


def field(source, key, pattern):
    match = re.search(rf'^  {key} "{pattern}"$', source, re.M)
    declarations = re.findall(rf'^[ \t]*{key}\b.*$', source, re.M)
    # The livecheck block refers to the main URL without declaring another download.
    declarations = [line for line in declarations if line != '    url :url']
    if not match or len(declarations) != 1:
        raise ValueError(f'Unexpected Homebrew {key} layout')
    return match


def rewrite_cask(source, version, digest):
    field(source, 'url', re.escape(CASK_URL))
    old = field(source, 'version', r'(\d+\.\d+\.\d+)')
    if tuple(map(int, old[1].split('.'))) > tuple(map(int, version.split('.'))):
        raise ValueError(f'Refusing to downgrade cask from {old[1]} to {version}')
    source = old.re.sub(f'  version "{version}"', source)
    checksum = field(source, 'sha256', r'[0-9a-f]{64}')
    return checksum.re.sub(f'  sha256 "{digest}"', source)


def main():
    if os.environ.get('DRY_RUN') != 'false':
        raise ValueError('No tap writes in dry runs')
    version, _ = metadata()
    app = CONFIG['app']
    archive = Path('release-assets', f'{app}-{version}.zip')
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    path = f'Casks/{app.lower()}.rb'
    for attempt in range(MAX_ATTEMPTS):
        current = api(path)
        source = base64.b64decode(current['content']).decode()
        updated = rewrite_cask(source, version, digest)
        if updated == source:
            return
        try:
            api(path, {'message': f'chore: update {app} cask to {version}',
                       'sha': current['sha'], 'branch': 'main',
                       'content': base64.b64encode(updated.encode()).decode()})
        except urllib.error.HTTPError as error:
            error.close()
            if error.code != 409 or attempt == MAX_ATTEMPTS - 1:
                raise
            continue
        if base64.b64decode(api(path)['content']).decode() != updated:
            raise ValueError(f'{path} readback mismatch')
        return


if __name__ == '__main__':
    main()
