from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "server"))

from app.saic.crypto import (  # noqa: E402
    aes_decrypt_hex,
    aes_encrypt_hex,
    decrypt_response_body,
    hmac_sha256_hex,
    md5_hex,
    sha1_hex,
    sha256_hex,
    sign_request,
)

VECTORS = json.loads((ROOT / "tests" / "saic-crypto-vectors.json").read_text(encoding="utf-8"))


def test_hashes() -> None:
    h = VECTORS["hashes"]
    assert md5_hex(h["input"]) == h["md5"]
    assert sha1_hex(h["input"]) == h["sha1"]
    assert sha256_hex(h["input"]) == h["sha256"]
    assert hmac_sha256_hex(h["hmacKey"], h["input"]) == h["hmacSha256"]


def test_aes_roundtrip() -> None:
    a = VECTORS["aes"]
    encrypted = aes_encrypt_hex(a["plain"], a["keyHex"], a["ivHex"])
    assert encrypted == a["cipherHex"]
    decrypted = aes_decrypt_hex(a["cipherHex"], a["keyHex"], a["ivHex"])
    assert decrypted == a["plain"]


def test_signed_requests() -> None:
    for req in VECTORS["requests"]:
        signed = sign_request(
            url=req["url"],
            base_uri=req["baseUri"],
            region=req["region"],
            tenant_id=req["tenantId"],
            token=req["token"],
            content_type=req["contentType"],
            body=req["body"],
            timestamp_ms=req["timestampMs"],
        )
        assert signed.path == req["expectedPath"], req["name"]
        assert signed.body == req["expectedBody"], req["name"]
        assert signed.headers["APP-VERIFICATION-STRING"] == req["expectedVerification"], req["name"]
        assert signed.headers["REGION"] == req["region"], req["name"]
        assert signed.headers["tenant-id"] == req["tenantId"], req["name"]
        if req["token"]:
            assert signed.headers["blade-auth"] == req["token"], req["name"]
        else:
            assert "blade-auth" not in signed.headers, req["name"]


def test_response_decrypt() -> None:
    r = VECTORS["responseDecrypt"]
    plain = decrypt_response_body(
        r["rawBody"],
        {
            "APP-SEND-DATE": r["sendDate"],
            "ORIGINAL-CONTENT-TYPE": r["originalContentType"],
        },
    )
    assert plain == r["expectedPlain"]
