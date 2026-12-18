"""Pinned research entry adapter: stdin screenshots, stdout only review positions."""
import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from contextlib import redirect_stdout


def validate_images(raw, ocr_python):
    # The separate OCR environment owns Pillow. Do not import its packages
    # into the Transformer/ONNX process where binary dependencies differ.
    check = """
import base64, io, json, sys
from PIL import Image
for encoded in json.load(sys.stdin):
    with Image.open(io.BytesIO(base64.b64decode(encoded, validate=True))) as image:
        width, height = image.size
        if image.format not in ('PNG','JPEG') or width * height > 12000000:
            raise ValueError('unsupported image')
        image.verify()
"""
    payload = json.dumps([base64.b64encode(v).decode('ascii') for v in raw]).encode('ascii')
    subprocess.run([str(ocr_python), '-I', '-B', '-c', check], input=payload,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True, timeout=20)


def main():
    region = Path(sys.argv[1]).resolve(strict=True)
    sys.path.insert(0, str(region))
    os.environ.update(CUDA_VISIBLE_DEVICES='', HF_HUB_OFFLINE='1',
                      TRANSFORMERS_OFFLINE='1', OMP_NUM_THREADS='1')
    with redirect_stdout(sys.stderr):
        from entry import HOME, OCR
        # This is the same CPU ONNX load path as the pinned research entry.
        sys.path.append(str(HOME / 'venv-cpu/Lib/site-packages'))
        from paddle_entry import verify
        from panel_entry import paired
        from review_result import positions

        raw = [base64.b64decode(v, validate=True) for v in json.load(sys.stdin)]
        if not 1 <= len(raw) <= 4:
            raise ValueError('image count')
        validate_images(raw, OCR)
        verify()
        data, parity = paired(raw)
        if parity['identical'] is not True:
            raise ValueError('inconsistent forwards')
        for photo, page in zip(raw, data['pages'], strict=True):
            if hashlib.sha256(photo).hexdigest() != page['sha256']:
                raise ValueError('source binding')
        export = positions(data['panel_visual'])
    print(json.dumps(export, ensure_ascii=True, separators=(',', ':')))


if __name__ == '__main__':
    try:
        main()
    except Exception:
        raise SystemExit(1)
