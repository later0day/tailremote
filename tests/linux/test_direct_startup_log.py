"""Compile and execute the production startup formatter with synthetic URLs.

Runs on macOS too; does not claim to run the full Linux host.
"""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class DirectStartupLogTests(unittest.TestCase):
    def test_production_formatter_never_prints_direct_credentials(self):
        root = Path(__file__).resolve().parents[2]
        source = r'''
#include "util/tr_startup_log.h"
int main(int argc, char **argv) {
    tr_print_startup(stdout, "test", argc > 1, 8123,
        argc > 1 ? "http://192.0.2.5:8123/?token=synthetic-private-fixture"
                 : "https://own-fixture.example");
    return 0;
}
'''
        with tempfile.TemporaryDirectory(prefix='tr-log-test-') as directory:
            path = Path(directory)
            (path / 'fixture.c').write_text(source)
            subprocess.run([os.environ.get('CC', 'cc'), '-std=c11', '-Wall', '-Werror',
                            '-I', str(root / 'linux/src'), str(path / 'fixture.c'),
                            '-o', str(path / 'fixture')], check=True, capture_output=True)
            direct = subprocess.run([str(path / 'fixture'), 'direct'], check=True, capture_output=True, text=True).stdout
            self.assertIn('Direct authentication enabled', direct)
            for forbidden in ['synthetic-private-fixture', '?token=', '192.0.2.5', 'Auth Token:']:
                self.assertNotIn(forbidden, direct)
            native = subprocess.run([str(path / 'fixture')], check=True, capture_output=True, text=True).stdout
            self.assertIn('Viewer URL: https://own-fixture.example', native)
            self.assertIn('http://127.0.0.1:8123', native)


if __name__ == '__main__':
    unittest.main()
