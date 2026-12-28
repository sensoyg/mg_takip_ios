import { describe, expect, it } from 'vitest';
import vectors from './saic-crypto-vectors.json';
import {
  aesDecryptHex,
  aesEncryptHex,
  decryptResponseBody,
  hmacSha256Hex,
  md5Hex,
  sha1Hex,
  sha256Hex,
  signRequest,
} from '../src/core/saic/crypto';

describe('SAIC crypto golden vectors', () => {
  it('matches hash primitives', () => {
    expect(md5Hex(vectors.hashes.input)).toBe(vectors.hashes.md5);
    expect(sha1Hex(vectors.hashes.input)).toBe(vectors.hashes.sha1);
    expect(sha256Hex(vectors.hashes.input)).toBe(vectors.hashes.sha256);
    expect(hmacSha256Hex(vectors.hashes.hmacKey, vectors.hashes.input)).toBe(
      vectors.hashes.hmacSha256,
    );
  });

  it('matches AES-128-CBC encrypt/decrypt', () => {
    expect(aesEncryptHex(vectors.aes.plain, vectors.aes.keyHex, vectors.aes.ivHex)).toBe(
      vectors.aes.cipherHex,
    );
    expect(aesDecryptHex(vectors.aes.cipherHex, vectors.aes.keyHex, vectors.aes.ivHex)).toBe(
      vectors.aes.plain,
    );
  });

  it.each(vectors.requests)('matches signRequest for $name', (req) => {
    const signed = signRequest({
      url: req.url,
      baseUri: req.baseUri,
      region: req.region,
      tenantId: req.tenantId,
      token: req.token,
      contentType: req.contentType ?? undefined,
      body: req.body || undefined,
      timestampMs: req.timestampMs,
    });
    expect(signed.path).toBe(req.expectedPath);
    expect(signed.body).toBe(req.expectedBody);
    expect(signed.headers['APP-VERIFICATION-STRING']).toBe(req.expectedVerification);
  });

  it('decrypts encrypted SAIC response body', () => {
    const plain = decryptResponseBody(vectors.responseDecrypt.rawBody, {
      'app-send-date': vectors.responseDecrypt.sendDate,
      'original-content-type': vectors.responseDecrypt.originalContentType,
    });
    expect(plain).toBe(vectors.responseDecrypt.expectedPlain);
  });
});
