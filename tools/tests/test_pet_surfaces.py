"""用真实浏览器验证独立舞台的卡片命中、滚动跟随和切页清理。"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


CHROME = shutil.which('google-chrome') or shutil.which('chromium')
ASSETS = Path(__file__).resolve().parents[2] / 'shared/plugin-shell/assets'


@unittest.skipUnless(CHROME, '需要 Chromium')
class PetSurfacesTest(unittest.TestCase):
    def test_card_tracking(self):
        with tempfile.TemporaryDirectory() as directory:
            page = Path(directory) / 'stage.html'
            page.write_text('''<!doctype html><body><div id="app"></div>
              <script src="''' + (ASSETS / 'agent-pet-surfaces.js').as_uri() + '''"></script>
              <script>
                const check = ok => { if (!ok) throw Error('invalid support') }
                const cards = () => document.querySelectorAll('.v-card')
                __mpPetSurfaces([[1, -40, 200, 240], [2, 10, -5, 200], [3, innerWidth, 100, 50]])
                check(cards().length === 1)
                const card = cards()[0]
                check(document.elementsFromPoint(100, 202)[0] === card)
                check(card.getBoundingClientRect().width === 200)
                __mpPetSurfaces([[1, 30, 150, 200]])
                check(document.elementsFromPoint(100, 152)[0] === card)
                check(!document.elementsFromPoint(100, 202).includes(card))
                __mpPetSurfaces([[4, 30, 150, 200]])
                check(!card.isConnected && cards().length === 1)
                __mpPetSurfaces([[5, 12, 180, 96], [6, 118, 180, 96], [7, -80, 180, 96]])
                check(cards().length === 2)
                for (const [index, center] of [60, 166].entries()) {
                  const poster = cards()[index]
                  const rect = poster.getBoundingClientRect()
                  check(rect.width >= 120 && rect.left + rect.width / 2 === center)
                  check(document.elementsFromPoint(center, 182)[0] === poster)
                }
                __mpPetSurfaces([])
                check(cards().length === 0)
                document.title = 'passed'
              </script>''', encoding='utf-8')
            args = [CHROME, '--headless', '--disable-gpu', '--disable-dev-shm-usage',
                    '--dump-dom', '--user-data-dir=' + str(page.parent / 'profile'), page.as_uri()]
            if hasattr(os, 'geteuid') and os.geteuid() == 0:
                args.insert(1, '--no-sandbox')
            result = subprocess.run(args, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('<title>passed</title>', result.stdout, result.stderr)
