from __future__ import annotations

import hashlib
import hmac
import time
from dataclasses import dataclass

from cryptography.hazmat.primitives import padding
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes


def md5_hex(value: str) -> str:
    return hashlib.md5(value.encode("utf-8")).hexdigest()


def sha1_hex(value: str) -> str:
    return hashlib.sha1(value.encode("utf-8")).hexdigest()


def sha256_hex(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def hmac_sha256_hex(key: str, message: str) -> str:
    return hmac.new(key.encode("utf-8"), message.encode("utf-8"), hashlib.sha256).hexdigest()


def aes_encrypt_hex(plain: str, key_hex: str, iv_hex: str) -> str:
    padder = padding.PKCS7(128).padder()
    padded = padder.update(plain.encode("utf-8")) + padder.finalize()
    cipher = Cipher(algorithms.AES(bytes.fromhex(key_hex)), modes.CBC(bytes.fromhex(iv_hex)))
    encryptor = cipher.encryptor()
    return (encryptor.update(padded) + encryptor.finalize()).hex()


def aes_decrypt_hex(cipher_hex: str, key_hex: str, iv_hex: str) -> str:
    cipher = Cipher(algorithms.AES(bytes.fromhex(key_hex)), modes.CBC(bytes.fromhex(iv_hex)))
    decryptor = cipher.decryptor()
    padded = decryptor.update(bytes.fromhex(cipher_hex)) + decryptor.finalize()
    unpadder = padding.PKCS7(128).unpadder()
    raw = unpadder.update(padded) + unpadder.finalize()
    return raw.decode("utf-8")


def normalize_content_type(content_type: str | None) -> str:
    if not content_type:
        return "application/json"
    if "multipart" in content_type:
        return "multipart/form-data"
    if "x-www-form-urlencoded" in content_type:
        return "application/x-www-form-urlencoded"
    return "application/json"


def verification_string(
    *,
    path: str,
    timestamp: str,
    tenant_id: str,
    content_type: str,
    plain_body: str,
    token: str,
) -> str:
    key_input = md5_hex(path + tenant_id + token + "app") + timestamp + "1" + content_type
    encrypt_key = md5_hex(key_input)
    encrypt_iv = md5_hex(timestamp)
    encrypted_body = aes_encrypt_hex(plain_body, encrypt_key, encrypt_iv) if plain_body else ""
    message = path + tenant_id + token + "app" + timestamp + "1" + content_type + encrypted_body
    return hmac_sha256_hex(md5_hex(encrypt_key + timestamp), message)


@dataclass(frozen=True)
class SignedRequest:
    body: str
    headers: dict[str, str]
    path: str
    timestamp: str


def sign_request(
    *,
    url: str,
    base_uri: str,
    region: str,
    tenant_id: str,
    token: str = "",
    content_type: str | None = None,
    body: str = "",
    timestamp_ms: int | None = None,
) -> SignedRequest:
    timestamp = str(timestamp_ms if timestamp_ms is not None else int(time.time() * 1000))
    path = url.replace(base_uri, "/", 1)
    original = content_type
    effective_ct = "application/json" if original is None else original
    out_body = body or ""
    plain_for_signature = ""

    if body and "multipart" not in (original or ""):
        effective_ct = normalize_content_type(original)
        plain_for_signature = body.strip()
        if plain_for_signature:
            encrypt_key = md5_hex(md5_hex(path + tenant_id + token + "app") + timestamp + "1" + effective_ct)
            encrypt_iv = md5_hex(timestamp)
            out_body = aes_encrypt_hex(plain_for_signature, encrypt_key, encrypt_iv)

    headers: dict[str, str] = {
        "User-Agent": "Europe/2.1.0 (iPad; iOS 18.5; Scale/2.00)",
        "Content-Type": f"{effective_ct};charset=utf-8",
        "Accept": "application/json",
        "REGION": region,
        "APP-SEND-DATE": timestamp,
        "APP-CONTENT-ENCRYPTED": "1",
        "tenant-id": tenant_id,
        "User-Type": "app",
        "APP-LANGUAGE-TYPE": "en",
        "APP-VERIFICATION-STRING": verification_string(
            path=path,
            timestamp=timestamp,
            tenant_id=tenant_id,
            content_type=effective_ct,
            plain_body=plain_for_signature,
            token=token,
        ),
        "ORIGINAL-CONTENT-TYPE": effective_ct,
    }
    if token:
        headers["blade-auth"] = token
    return SignedRequest(body=out_body, headers=headers, path=path, timestamp=timestamp)


def decrypt_response_body(raw_body: str, headers: dict[str, str]) -> str:
    trimmed = raw_body.strip()
    if not trimmed:
        return raw_body
    lower = {k.lower(): v for k, v in headers.items()}
    send_date = lower.get("app-send-date")
    original_type = lower.get("original-content-type")
    if not send_date or not original_type:
        return raw_body
    try:
        key = md5_hex(send_date + "1" + original_type)
        iv = md5_hex(send_date)
        plain = aes_decrypt_hex(trimmed, key, iv)
        return plain or raw_body
    except Exception:
        return raw_body
