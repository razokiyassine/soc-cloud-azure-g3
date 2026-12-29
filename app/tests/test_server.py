import importlib.util
import os
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import MagicMock

# Offline tests: database adapter simulated; no claim of PostgreSQL connectivity.
os.environ.update(LAB_LOGIN_TOKEN="test-token", DB_PASSWORD="test-password")
mock_psycopg = types.SimpleNamespace(connect=MagicMock(), Error=Exception)
sys.modules['psycopg'] = mock_psycopg
spec = importlib.util.spec_from_file_location('lab_app', Path(__file__).parents[1]/'server.py')
app = importlib.util.module_from_spec(spec)
spec.loader.exec_module(app)

class SafetyTests(unittest.TestCase):
    def test_valid_and_invalid_login(self):
        self.assertTrue(app.verify_login('lab-user','test-token'))
        self.assertFalse(app.verify_login('lab-user','wrong'))
        self.assertFalse(app.verify_login('other','test-token'))
        self.assertFalse(app.verify_login('lab-user',None))
    def test_sanitizes_user(self):
        self.assertEqual(app.safe_name('lab-user'), 'lab-user')
        self.assertEqual(app.safe_name('bad\nlog'), 'invalid-user')
        self.assertEqual(app.safe_name('x'*49), 'invalid-user')
    def test_parameterized_insert(self):
        app.record('lab-user','10.42.20.4','failure')
        args = mock_psycopg.connect.return_value.__enter__.return_value.execute.call_args.args
        self.assertIn('VALUES (%s, %s, %s)', args[0])
        self.assertEqual(args[1],('lab-user','10.42.20.4','failure'))
        self.assertNotIn('test-password', args[0])

if __name__=='__main__': unittest.main()
