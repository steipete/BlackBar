#!/usr/bin/env python3
"""Open a narrowly scoped Homebrew PR for the verified release."""
import base64
import hashlib
from pathlib import Path
import re
import subprocess
import tempfile
from release import CONFIG, api, metadata

version, _ = metadata()
app = CONFIG['app']
name = app.lower()
tap = 'steipete/homebrew-tap'
branch = f'release/{name}-{version}'
archive = f'{app}-{version}.zip'
cask_digest = hashlib.sha256(Path('release-assets', archive).read_bytes()).hexdigest()
current = api(f'repos/{tap}/git/ref/heads/main')['object']['sha']
path = f'Casks/{name}.rb'
response = api(f'repos/{tap}/contents/{path}?ref={current}')
source = base64.b64decode(response['content']).decode()
source, count = re.subn(r'(?m)^  version "[^"]+"$', f'  version "{version}"', source)
assert count == 1, 'Unexpected cask version layout'
source, count = re.subn(r'(?m)^  sha256 "[0-9a-f]+"$', f'  sha256 "{cask_digest}"', source)
assert count == 1, 'Unexpected Homebrew checksum layout'
api(f'repos/{tap}/git/refs', ref=f'refs/heads/{branch}', sha=current)
api(f'repos/{tap}/contents/{path}', method='PUT', message=f'chore: update {name} to {version}',
    content=base64.b64encode(source.encode()).decode(), sha=response['sha'], branch=branch)
with tempfile.NamedTemporaryFile(mode='w', suffix='.md') as body:
    body.write(f'Updates {app} to [{version}](https://github.com/{CONFIG["repository"]}/releases/tag/v{version}).\n\nThe macOS checksum comes from the signed, notarized release archive verified by the release workflow.\n')
    body.flush()
    subprocess.run(['gh', 'pr', 'create', '--repo', tap, '--base', 'main', '--head', branch, '--title', f'chore: update {name} to {version}', '--body-file', body.name], check=True)
