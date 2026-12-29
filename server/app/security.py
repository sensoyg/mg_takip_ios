from __future__ import annotations

import base64
import hashlib
import hmac
import os
import secrets
from pathlib import Path

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

SCRYPT_N = 16384
SCRYPT_R = 8
SCRYPT_P = 1
SCRYPT_DKLEN = 32


def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    derived = hashlib.scrypt(
        password.encode("utf-8"),
        salt=salt,
        n=SCRYPT_N,
        r=SCRYPT_R,
        p=SCRYPT_P,
        dklen=SCRYPT_DKLEN,
    )
    return f"scrypt${salt.hex()}${derived.hex()}"


def verify_password(password: str, stored_hash: str) -> bool:
    try:
        scheme, salt_hex, expected_hex = stored_hash.split("$", 2)
        if scheme != "scrypt":
            return False
        salt = bytes.fromhex(salt_hex)
        expected = bytes.fromhex(expected_hex)
    except ValueError:
        return False
    derived = hashlib.scrypt(
        password.encode("utf-8"),
        salt=salt,
        n=SCRYPT_N,
        r=SCRYPT_R,
        p=SCRYPT_P,
        dklen=len(expected),
    )
    return hmac.compare_digest(derived, expected)


def sha256_token(raw_token: str) -> str:
    return hashlib.sha256(raw_token.encode("utf-8")).hexdigest()


def generate_session_token() -> str:
    return f"mgt_s_{secrets.token_urlsafe(32)}"


def generate_device_key() -> tuple[str, str, str]:
    """Returns (plaintext_key, display_prefix, sha256_hash)."""
    raw = f"mgt_dev_{secrets.token_urlsafe(28)}"
    prefix = raw[:16]
    return raw, prefix, sha256_token(raw)


def _derive_aes_key(secret: str) -> bytes:
    return hashlib.sha256(f"mgtakip-secret-v1:{secret}".encode("utf-8")).digest()


def load_or_create_secret_key(configured_secret: str, key_path: Path) -> bytes:
    if configured_secret:
        return _derive_aes_key(configured_secret)
    key_path.parent.mkdir(parents=True, exist_ok=True)
    if key_path.exists():
        stored = key_path.read_text(encoding="utf-8").strip()
        if stored:
            return _derive_aes_key(stored)
    generated = secrets.token_urlsafe(48)
    key_path.write_text(generated, encoding="utf-8")
    try:
        os.chmod(key_path, 0o600)
    except OSError:
        pass
    return _derive_aes_key(generated)


class SecretBox:
    def __init__(self, key_bytes: bytes) -> None:
        if len(key_bytes) != 32:
            raise ValueError("AES-256-GCM key must be 32 bytes")
        self._aesgcm = AESGCM(key_bytes)

    def encrypt(self, plaintext: str) -> str:
        if not plaintext:
            return ""
        nonce = secrets.token_bytes(12)
        ciphertext = self._aesgcm.encrypt(nonce, plaintext.encode("utf-8"), None)
        return base64.b64encode(nonce + ciphertext).decode("ascii")

    def decrypt(self, encoded: str) -> str:
        if not encoded:
            return ""
        blob = base64.b64decode(encoded.encode("ascii"))
        nonce, ciphertext = blob[:12], blob[12:]
        return self._aesgcm.decrypt(nonce, ciphertext, None).decode("utf-8")
