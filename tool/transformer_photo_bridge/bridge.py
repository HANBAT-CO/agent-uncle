"""Loopback-only, read-only developer bridge for screenshot review."""
import argparse
import base64
import binascii
import hmac
import hashlib
import json
import os
from pathlib import Path
import re
import ssl
import subprocess
import time
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = 18447
MAX_RAW = 12 * 1024 * 1024
MAX_SINGLE = 10 * 1024 * 1024
MAX_WIRE = MAX_RAW * 4 // 3 + 2048
MAX_RESPONSE = 256 * 1024
PIN = 'a5a0489fc5c982ac0d87f069f150e86ee06e9293'
PNG = b'\x89PNG\r\n\x1a\n'
JPEG = b'\xff\xd8\xff'
RECEIPT_HEADER = 'x-transformer-review-receipt'


def decode(raw):
    envelope = json.loads(raw.decode('utf-8'))
    if (not isinstance(envelope, dict) or set(envelope) != {'version', 'photos'}
            or type(envelope['version']) != int or envelope['version'] != 1):
        raise ValueError('schema')
    photos = envelope['photos']
    if not isinstance(photos, list) or not 1 <= len(photos) <= 4:
        raise ValueError('count')
    output, total = [], 0
    for photo in photos:
        if (not isinstance(photo, dict) or set(photo) != {'mime', 'data'}
                or not isinstance(photo['mime'], str)
                or not isinstance(photo['data'], str)):
            raise ValueError('photo')
        signature = {'image/png': PNG, 'image/jpeg': JPEG}.get(photo['mime'])
        if signature is None:
            raise ValueError('mime')
        data = base64.b64decode(photo['data'], validate=True)
        total += len(data)
        if not data.startswith(signature) or len(data) > MAX_SINGLE or total > MAX_RAW:
            raise ValueError('image')
        output.append(data)
    return output


def validate_review(review, count):
    # Independently reproject even the runner's response. Exclude all text,
    # shop, decisions and evidence identifiers at the HTTP boundary.
    flags = dict(positive=False, approval=False, confirmation=False, execution='deny')
    if (not isinstance(review, dict)
            or set(review) != {'version', 'positions', 'manual_reviews', *flags}
            or type(review['version']) != int or review['version'] != 1
            or review['manual_reviews'] != []
            or any(type(review[k]) != type(v) or review[k] != v for k, v in flags.items())
            or not isinstance(review['positions'], list) or len(review['positions']) > 256):
        raise ValueError('result')
    output = []
    for position in review['positions']:
        if (not isinstance(position, dict)
                or set(position) != {'page', 'boxes', 'purpose', 'request', *flags}
                or type(position['page']) != int or not 0 <= position['page'] < count
                or position['purpose'] != 'position_only' or position['request'] != 'unverified'
                or any(type(position[k]) != type(v) or position[k] != v for k, v in flags.items())
                or not isinstance(position['boxes'], list) or not 1 <= len(position['boxes']) <= 2):
            raise ValueError('position')
        boxes = []
        for box in position['boxes']:
            if (not isinstance(box, list) or len(box) != 4
                    or not all(type(x) == int and 0 <= x <= 16000000 for x in box)
                    or not (box[0] < box[2] and box[1] < box[3])):
                raise ValueError('box')
            boxes.append(box[:])
        output.append(dict(page=position['page'], boxes=boxes, purpose='position_only',
                           request='unverified', **flags))
    return dict(version=1, positions=output, manual_reviews=[], **flags)


def sign_receipt(raw, key):
    data = dict(v=1, nonce=str(uuid.uuid4()), expires=int(time.time()) + 300,
                sha256=[hashlib.sha256(photo).hexdigest() for photo in raw])
    payload = json.dumps(data, separators=(',', ':')).encode('utf-8')
    encoded = base64.urlsafe_b64encode(payload).rstrip(b'=')
    return encoded.decode('ascii') + '.' + hmac.new(
        key.encode('ascii'), encoded, hashlib.sha256,
    ).hexdigest()


class LocalServer(HTTPServer):
    # No request queue during inference. Python's research model uses process-
    # global patching and must not service concurrent requests.
    def get_request(self):
        connection, address = super().get_request()
        connection.settimeout(8)
        return connection, address

    def handle_error(self, request, address):
        # Do not expose photo bytes, filenames, or model diagnostics.
        return


def create_server(address, tls, token, infer, receipt_key=''):
    if address[0] != '127.0.0.1' or not re.fullmatch(r'[0-9a-f]{64}', token):
        raise ValueError('loopback and per-run token required')
    if receipt_key and (receipt_key == token or not re.fullmatch(r'[0-9a-f]{64}', receipt_key)):
        raise ValueError('separate review signing key required')

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            return

        def reply(self, status, data, receipt=None):
            raw = json.dumps(data, ensure_ascii=True, separators=(',', ':')).encode('utf-8')
            self.send_response(status)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(raw)))
            self.send_header('Cache-Control', 'no-store')
            self.send_header('Connection', 'close')
            if receipt:
                self.send_header(RECEIPT_HEADER, receipt)
            self.end_headers()
            self.wfile.write(raw)

        def do_POST(self):
            if self.path != '/v1/review':
                return self.reply(404, {'error': 'not_found'})
            # Enforce TLS pairing and avoid credential comparisons on request bodies.
            auth = self.headers.get_all('Authorization', [])
            if (len(auth) != 1 or not hmac.compare_digest(
                    auth[0].encode('utf-8'), ('Bearer ' + token).encode('ascii'))):
                return self.reply(401, {'error': 'unauthorized'})
            if (self.headers.get_all('Content-Type', []) != ['application/json']
                    or self.headers.get_all('Transfer-Encoding', [])):
                return self.reply(415, {'error': 'format'})
            sizes = self.headers.get_all('Content-Length', [])
            if len(sizes) != 1 or not re.fullmatch(r'[0-9]{1,8}', sizes[0]):
                return self.reply(400, {'error': 'length'})
            size = int(sizes[0])
            if not 1 <= size <= MAX_WIRE:
                return self.reply(413, {'error': 'size'})
            try:
                body = self.rfile.read(size)
                if len(body) != size:
                    raise ValueError('length')
                raw = decode(body)
            except (ValueError, TimeoutError, binascii.Error, RecursionError):
                return self.reply(400, {'error': 'input'})
            try:
                export = validate_review(infer(raw), len(raw))
            except Exception:
                return self.reply(503, {'error': 'runner_unavailable'})
            receipt = None
            # Do not hand off ambiguous/empty results or oversized batches.
            # Every photo in a signed batch has an actual review position.
            if (receipt_key and len(raw) <= 2 and
                    {p['page'] for p in export['positions']} == set(range(len(raw)))):
                receipt = sign_receipt(raw, receipt_key)
            return self.reply(200, export, receipt)

    server = LocalServer(address, Handler)
    # A silent client cannot keep the TLS accept loop busy indefinitely.
    server.socket.settimeout(8)
    server.socket = tls.wrap_socket(server.socket, server_side=True,
                                    do_handshake_on_connect=False)
    return server


def pinned_runner(checkout, python):
    if os.name != 'nt':
        raise ValueError('pinned runner requires its Windows artifact bundle')
    checkout, python = Path(checkout).resolve(strict=True), Path(python).resolve(strict=True)
    region = checkout / 'research' / 'region_ocr'

    def verify_checkout():
        command = ['git', '--no-optional-locks', '-C', str(checkout)]
        if subprocess.check_output(command + ['rev-parse', 'HEAD']).decode().strip() != PIN:
            raise ValueError('revision')
        if subprocess.check_output(command + ['status', '--porcelain', '--untracked-files=all', '--', 'research', 'core']):
            raise ValueError('uncommitted runtime')
    verify_checkout()
    script = Path(__file__).resolve().with_name('worker_windows.py')

    def run(raw):
        verify_checkout()
        clean = os.environ.copy()
        for key in ('PYTHONPATH', 'PYTHONHOME', 'PYTHONSTARTUP',
                    'AGENT_UNCLE_TRANSFORMER_LOCAL_TOKEN',
                    'TRANSFORMER_TERRA_REVIEW_RECEIPT_KEY',
                    'TRANSFORMER_TERRA_REVIEW_OPENAI_KEY', 'OPENAI_API_KEY'):
            clean.pop(key, None)
        payload = json.dumps([base64.b64encode(item).decode('ascii') for item in raw]).encode('ascii')
        process = subprocess.run(
            [str(python), '-I', '-B', str(script), str(region)],
            input=payload, cwd=region, env=clean, timeout=160,
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True,
        )
        if len(process.stdout) > MAX_RESPONSE:
            raise ValueError('oversize export')
        return json.loads(process.stdout.decode('utf-8'))
    return run


def main():
    parser = argparse.ArgumentParser()
    for field in ('cert', 'key', 'checkout', 'python'):
        parser.add_argument('--' + field, required=True)
    args = parser.parse_args()
    token = os.environ.get('AGENT_UNCLE_TRANSFORMER_LOCAL_TOKEN', '')
    receipt_key = os.environ.get('TRANSFORMER_TERRA_REVIEW_RECEIPT_KEY', '')
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.load_cert_chain(args.cert, args.key)
    with create_server(('127.0.0.1', PORT), tls, token,
                       pinned_runner(args.checkout, args.python), receipt_key) as server:
        server.serve_forever()


if __name__ == '__main__':
    main()
