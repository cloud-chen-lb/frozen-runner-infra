import os
import pty
import select
import subprocess
import sys
import tempfile
import termios
import time
import unittest

SCRIPT = sys.argv.pop(1)
TOKEN = '123456:Fake_token-123'


class ChatIdTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        curl = os.path.join(self.tmp.name, 'curl')
        with open(curl, 'w') as f:
            f.write('''#!/usr/bin/env python3
import os, sys
config = sys.stdin.read()
assert sys.argv[1:] == ['--disable', '--noproxy', '*', '--silent', '--fail', '--max-time', '15', '--config', '-']
assert config == 'url = "https://api.telegram.org/bot123456:Fake_token-123/getUpdates"\\n'
if os.environ['CASE'] == 'error':
    print('raw private error', file=sys.stderr)
    sys.exit(22)
if os.environ['CASE'] == 'empty':
    print('{"ok":true,"result":[]}')
else:
    print('{"ok":true,"result":[{"update_id":1,"message":{"chat":{"id":-100123,"type":"supergroup"}}},{"update_id":2,"my_chat_member":{"chat":{"id":-100123,"type":"supergroup"}}},{"update_id":3,"message":{"chat":{"id":42,"type":"private"}}}]}')
''')
        os.chmod(curl, 0o755)
        self.env = dict(os.environ, PATH=self.tmp.name + os.pathsep + os.environ['PATH'])

    def tearDown(self):
        self.tmp.cleanup()

    def run_tty(self, case, token=TOKEN):
        pid, fd = pty.fork()
        if pid == 0:
            os.execve('/bin/bash', ['bash', SCRIPT], dict(self.env, CASE=case))
        output = b''
        deadline = time.monotonic() + 5
        while b'Bot Token:' not in output and time.monotonic() < deadline:
            ready, _, _ = select.select([fd], [], [], 0.1)
            if ready:
                try:
                    output += os.read(fd, 4096)
                except OSError:
                    break
        self.assertIn(b'Bot Token:', output)
        # Bash 可能先輸出提示，再關閉終端回顯；輸入前等待回顯確實關閉。
        deadline = time.monotonic() + 5
        while termios.tcgetattr(fd)[3] & termios.ECHO and time.monotonic() < deadline:
            time.sleep(0.001)
        self.assertFalse(termios.tcgetattr(fd)[3] & termios.ECHO, 'terminal echo remained enabled')
        os.write(fd, (token + '\n').encode())
        while True:
            ready, _, _ = select.select([fd], [], [], 5)
            self.assertTrue(ready, 'script timed out')
            try:
                data = os.read(fd, 4096)
                if not data:
                    break
                output += data
            except OSError:
                break
        _, status = os.waitpid(pid, 0)
        os.close(fd)
        self.assertNotIn(token.encode(), output)
        return os.waitstatus_to_exitcode(status), output.decode()

    def test_group_ids_are_filtered_and_deduplicated(self):
        status, output = self.run_tty('success')
        self.assertEqual(status, 0, output)
        self.assertEqual(output.count('-100123'), 1)
        self.assertNotIn('42', output)

    def test_empty_results_are_distinct_from_request_failure(self):
        empty_status, empty = self.run_tty('empty')
        error_status, error = self.run_tty('error')
        self.assertNotEqual(empty_status, 0)
        self.assertNotEqual(error_status, 0)
        self.assertNotEqual(empty, error)
        self.assertNotIn('raw private error', error)

    def test_invalid_token_is_rejected(self):
        status, _ = self.run_tty('success', 'bad token')
        self.assertNotEqual(status, 0)

    def test_piped_input_is_rejected(self):
        result = subprocess.run(['/bin/bash', SCRIPT], input=TOKEN + '\n', text=True,
                                capture_output=True, env=dict(self.env, CASE='success'))
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn(TOKEN, result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
