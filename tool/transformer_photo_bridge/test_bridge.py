"""Synthetic protocol tests; never launch any real model or load real photos."""
import base64
import http.client
import hashlib
import hmac
import json
from pathlib import Path
import ssl
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
import unittest

from bridge import create_server, PNG, validate_review

TOKEN = '1' * 64
KEY = '2' * 64
FLAGS = dict(positive=False, approval=False, confirmation=False, execution='deny')
POSITION = dict(page=0, boxes=[[0,1,2,3]], purpose='position_only',
                request='unverified', **FLAGS)
REVIEW = dict(version=1, positions=[POSITION], manual_reviews=[], **FLAGS)


class BridgeTest(unittest.TestCase):
    def test_strict_projection(self):
        self.assertEqual(validate_review(REVIEW, 1), REVIEW)
        for review in (dict(REVIEW, private='text'), dict(REVIEW, confirmation=True),
                       dict(REVIEW, positions=[dict(POSITION, approved=True)]),
                       dict(REVIEW, positions=[dict(POSITION, page=1)])):
            with self.assertRaises(ValueError):
                validate_review(review, 1)

    def test_https_loopback_accepts_only_authenticated_valid_input(self):
        with TemporaryDirectory() as work:
            cert, key = str(Path(work)/'cert.pem'), str(Path(work)/'key.pem')
            config = Path(work)/'openssl.cnf'
            config.write_text('[req]\ndistinguished_name=dn\nx509_extensions=ext\n'
                              '[dn]\nCN=127.0.0.1\n[ext]\nsubjectAltName=IP:127.0.0.1\n')
            subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
                            '-subj', '/CN=127.0.0.1', '-config', str(config),
                            '-days', '1', '-keyout', key, '-out', cert],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.load_cert_chain(cert, key)
            trusted = ssl.create_default_context(cafile=cert)
            calls = []

            def infer(raw):
                calls.append(raw)
                return REVIEW

            with create_server(('127.0.0.1', 0), tls, TOKEN, infer, KEY) as server:
                thread = Thread(target=server.serve_forever, daemon=True)
                thread.start()
                try:
                    def try_body(body, token=TOKEN):
                        conn = http.client.HTTPSConnection('127.0.0.1', server.server_port,
                                                           context=trusted, timeout=5)
                        try:
                            conn.request('POST', '/v1/review', json.dumps(body), {
                                'Authorization': 'Bearer ' + token,
                                'Content-Type': 'application/json',
                            })
                            res = conn.getresponse()
                            return res.status, json.loads(res.read()), res.getheader('x-transformer-review-receipt')
                        finally:
                            conn.close()

                    fake = PNG + b'synthetic'
                    body = dict(version=1, photos=[
                        dict(mime='image/png', data=base64.b64encode(fake).decode('ascii'))])
                    self.assertEqual(try_body(body, '0'*64)[0], 401)
                    self.assertEqual(try_body(dict(body, photos=[]))[0], 400)
                    self.assertEqual(calls, [])
                    status, review, receipt = try_body(body)
                    self.assertEqual((status, review), (200, REVIEW))
                    encoded, mac = receipt.split('.')
                    self.assertEqual(mac, hmac.new(KEY.encode('ascii'), encoded.encode('ascii'), hashlib.sha256).hexdigest())
                    proof = json.loads(base64.urlsafe_b64decode(encoded + '=' * (-len(encoded) % 4)))
                    self.assertEqual(proof['sha256'], [hashlib.sha256(fake).hexdigest()])
                    status, review, receipt = try_body(dict(body, photos=body['photos'] * 2))
                    self.assertEqual((status, review, receipt), (200, REVIEW, None))
                    self.assertEqual(calls, [[fake], [fake, fake]])
                finally:
                    server.shutdown()
                    thread.join(timeout=3)


if __name__ == '__main__':
    unittest.main()
