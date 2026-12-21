import base64
from contextlib import ExitStack
import hashlib
import io
import json
import os
from pathlib import Path
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

import homebrew

VERSION = '1.10.0'
ZIP_SHA = hashlib.sha256(b'verified zip').hexdigest()


def cask(version='1.9.0', digest='a' * 64):
    return (f'  version "{version}"\n  sha256 "{digest}"\n'
            '  url "https://github.com/steipete/BlackBar/releases/download/v#{version}/BlackBar-#{version}.zip"\n'
            '  livecheck do\n    url :url\n  end\n')


def blob(text, sha='old'):
    return io.BytesIO(json.dumps({'sha': sha, 'content': base64.b64encode(text.encode()).decode()}).encode())


def failure(code):
    return HTTPError('https://api.github.com/', code, 'API error', {}, io.BytesIO())


CASK = 'https://api.github.com/repos/steipete/homebrew-tap/contents/Casks/blackbar.rb'
CURRENT = cask(VERSION, ZIP_SHA)


class HomebrewTests(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        stack.enter_context(patch.dict(os.environ, DRY_RUN='false', GH_TOKEN=''))
        stack.enter_context(patch.object(homebrew, 'metadata', return_value=(VERSION, '12')))
        self.archive = stack.enter_context(patch.object(Path, 'read_bytes', autospec=True, return_value=b'verified zip'))
        self.http = stack.enter_context(patch('urllib.request.urlopen'))

    def test_update_and_readback(self):
        self.http.side_effect = [blob(cask()), io.BytesIO(b'{}'), blob(CURRENT)]
        homebrew.main()
        self.archive.assert_called_once_with(Path('release-assets/BlackBar-1.10.0.zip'))
        requests = [call.args[0] for call in self.http.call_args_list]
        self.assertEqual([(r.method, r.full_url) for r in requests],
                         [('GET', CASK + '?ref=main'), ('PUT', CASK), ('GET', CASK + '?ref=main')])
        data = json.loads(requests[1].data)
        self.assertEqual((data['branch'], data['sha']), ('main', 'old'))
        self.assertEqual(base64.b64decode(data['content']).decode(), CURRENT)

    def test_already_current(self):
        self.http.side_effect = [blob(CURRENT)]
        homebrew.main()
        self.http.assert_called_once()

    def test_stale_sha_rewrites_fresh_source(self):
        extra = '  name "BlackBar"\n'
        self.http.side_effect = [blob(cask()), failure(409), blob(cask(VERSION) + extra, 'fresh'),
                                 io.BytesIO(b'{}'), blob(CURRENT + extra)]
        homebrew.main()
        retry = json.loads(self.http.call_args_list[3].args[0].data)
        self.assertEqual(retry['sha'], 'fresh')
        self.assertEqual(base64.b64decode(retry['content']).decode(), CURRENT + extra)

    def test_refuses_downgrade_after_conflict(self):
        self.http.side_effect = [blob(cask()), failure(409), blob(cask('1.11.0'))]
        with self.assertRaisesRegex(ValueError, 'downgrade'):
            homebrew.main()

    def test_conflicts_are_bounded_and_other_errors_propagate(self):
        for code, attempts in [(409, 3), (403, 1)]:
            with self.subTest(code=code):
                self.http.reset_mock()
                self.http.side_effect = [reply for _ in range(attempts) for reply in (blob(cask()), failure(code))]
                with self.assertRaises(HTTPError) as raised:
                    homebrew.main()
                self.assertEqual(raised.exception.code, code)
                self.assertEqual(self.http.call_count, attempts * 2)

    def test_unexpected_layout_never_writes(self):
        for source in [cask('latest'), cask() + '  version "1.2.3"\n', cask(digest='bad'),
                       cask() + '  sha256 :no_check\n', cask() + '    sha256 :no_check\n']:
            with self.subTest(source=source):
                self.http.side_effect = [blob(source)]
                with self.assertRaisesRegex(ValueError, 'layout'):
                    homebrew.main()

    def test_rejects_pinned_cask_download(self):
        pinned = cask().replace('#{version}', '1.9.0')
        self.http.side_effect = [blob(pinned)]
        with self.assertRaisesRegex(ValueError, 'url layout'):
            homebrew.main()

    def test_readback_mismatch_fails(self):
        self.http.side_effect = [blob(cask()), io.BytesIO(b'{}'), blob(cask())]
        with self.assertRaisesRegex(ValueError, 'readback'):
            homebrew.main()

    def test_dry_run_is_offline(self):
        with patch.dict(os.environ, DRY_RUN='true'), self.assertRaisesRegex(ValueError, 'dry run'):
            homebrew.main()
        self.http.assert_not_called()
