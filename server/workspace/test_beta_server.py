import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest
from beta_server import COLLECTIONS, create_server


class WorkspaceTests(unittest.TestCase):
    def test_empty_and_concurrent_updates(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with create_server(root, 0) as server:
                threading.Thread(target=server.serve_forever, daemon=True).start()
                auth = "Bearer " + (root / "client-token").read_text()
                try:
                    def send(method="GET", tag="", payload=None, authorization=auth):
                        conn = http.client.HTTPConnection(*server.server_address, timeout=4)
                        conn.request(method, "/v2/workspace", payload,
                                     {"Authorization": authorization, "If-Match": tag})
                        response = conn.getresponse()
                        result = response.status, response.getheader("ETag"), response.read()
                        conn.close()
                        return result

                    self.assertEqual(send(authorization="")[0], 401)
                    status, tag, raw = send()
                    self.assertEqual((status, tag), (200, '"0"'))
                    doc = json.loads(raw)
                    self.assertTrue(all(doc[key] == [] for key in COLLECTIONS))
                    self.assertEqual(send("PUT", tag, b"SQLite format 3")[0], 422)
                    self.assertEqual(send("PUT", tag, b"{}")[0], 422)
                    updated = send("PUT", tag, raw)
                    self.assertEqual(updated[:2], (200, '"1"'))
                    self.assertEqual(send("PUT", tag, raw)[0], 412)
                    self.assertEqual(send(), (200, '"1"', raw))
                finally:
                    server.shutdown()
