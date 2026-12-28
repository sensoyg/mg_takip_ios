import CommonCrypto
import CryptoKit
import Foundation

/// Byte-exact Swift port of `src/core/saic/crypto.ts`.
public enum MgtSaicCrypto {
    public struct SignedRequest {
        public let body: String
        public let headers: [String: String]
        public let path: String
        public let timestamp: String
    }

    public static func md5Hex(_ value: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(value.utf8))
        return hexString(digest)
    }

    public static func sha1Hex(_ value: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(value.utf8))
        return hexString(digest)
    }

    public static func sha256Hex(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return hexString(digest)
    }

    public static func hmacSha256Hex(key: String, message: String) -> String {
        let symKey = SymmetricKey(data: Data(key.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: symKey)
        return hexString(mac)
    }

    public static func aesEncryptHex(plain: String, keyHex: String, ivHex: String) -> String {
        guard let keyData = dataFromHex(keyHex),
              let ivData = dataFromHex(ivHex) else {
            return ""
        }
        let plainData = Data(plain.utf8)
        let bufferSize = plainData.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: bufferSize)
        var numBytesEncrypted = 0

        let status = plainData.withUnsafeBytes { plainPtr in
            keyData.withUnsafeBytes { keyPtr in
                ivData.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress,
                        keyData.count,
                        ivPtr.baseAddress,
                        plainPtr.baseAddress,
                        plainData.count,
                        &outBytes,
                        bufferSize,
                        &numBytesEncrypted
                    )
                }
            }
        }
        guard status == kCCSuccess else { return "" }
        return hexString(outBytes.prefix(numBytesEncrypted))
    }

    public static func aesDecryptHex(cipherHex: String, keyHex: String, ivHex: String) -> String {
        guard let cipherData = dataFromHex(cipherHex),
              let keyData = dataFromHex(keyHex),
              let ivData = dataFromHex(ivHex) else {
            return ""
        }
        let bufferSize = cipherData.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: bufferSize)
        var numBytesDecrypted = 0

        let status = cipherData.withUnsafeBytes { cipherPtr in
            keyData.withUnsafeBytes { keyPtr in
                ivData.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress,
                        keyData.count,
                        ivPtr.baseAddress,
                        cipherPtr.baseAddress,
                        cipherData.count,
                        &outBytes,
                        bufferSize,
                        &numBytesDecrypted
                    )
                }
            }
        }
        guard status == kCCSuccess else { return "" }
        return String(data: Data(outBytes.prefix(numBytesDecrypted)), encoding: .utf8) ?? ""
    }

    public static func normalizeContentType(_ contentType: String?) -> String {
        guard let contentType, !contentType.isEmpty else { return "application/json" }
        if contentType.contains("multipart") { return "multipart/form-data" }
        if contentType.contains("x-www-form-urlencoded") {
            return "application/x-www-form-urlencoded"
        }
        return "application/json"
    }

    public static func verificationString(
        path: String,
        timestamp: String,
        tenantId: String,
        contentType: String,
        plainBody: String,
        token: String
    ) -> String {
        let key = md5Hex(path + tenantId + token + "app") + timestamp + "1" + contentType
        let encryptKey = md5Hex(key)
        let encryptIv = md5Hex(timestamp)
        let encryptedBody = plainBody.isEmpty ? "" : aesEncryptHex(plain: plainBody, keyHex: encryptKey, ivHex: encryptIv)
        let message = path + tenantId + token + "app" + timestamp + "1" + contentType + encryptedBody
        return hmacSha256Hex(key: md5Hex(encryptKey + timestamp), message: message)
    }

    public static func signRequest(
        url: String,
        baseUri: String,
        region: String,
        tenantId: String,
        token: String,
        contentType original: String? = nil,
        body rawBody: String? = nil,
        timestampMs: Int64? = nil
    ) -> SignedRequest {
        let ts = String(timestampMs ?? Int64(Date().timeIntervalSince1970 * 1000.0))
        let path: String
        if let range = url.range(of: baseUri) {
            path = url.replacingCharacters(in: range, with: "/")
        } else {
            path = url
        }
        var contentType = original ?? "application/json"
        var body = rawBody ?? ""
        var plainForSignature = ""

        if let rawBody, !rawBody.isEmpty, !(original ?? "").contains("multipart") {
            contentType = normalizeContentType(original)
            plainForSignature = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
            if !plainForSignature.isEmpty {
                let key = md5Hex(md5Hex(path + tenantId + token + "app") + ts + "1" + contentType)
                let iv = md5Hex(ts)
                body = aesEncryptHex(plain: plainForSignature, keyHex: key, ivHex: iv)
            }
        }

        var headers: [String: String] = [
            "User-Agent": "Europe/2.1.0 (iPad; iOS 18.5; Scale/2.00)",
            "Content-Type": "\(contentType);charset=utf-8",
            "Accept": "application/json",
            "REGION": region,
            "APP-SEND-DATE": ts,
            "APP-CONTENT-ENCRYPTED": "1",
            "tenant-id": tenantId,
            "User-Type": "app",
            "APP-LANGUAGE-TYPE": "en",
            "APP-VERIFICATION-STRING": verificationString(
                path: path,
                timestamp: ts,
                tenantId: tenantId,
                contentType: contentType,
                plainBody: plainForSignature,
                token: token
            ),
            "ORIGINAL-CONTENT-TYPE": contentType,
        ]
        if !token.isEmpty {
            headers["blade-auth"] = token
        }
        return SignedRequest(body: body, headers: headers, path: path, timestamp: ts)
    }

    public static func decryptResponseBody(rawBody: String, headers: [String: String]) -> String {
        let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return rawBody }
        let sendDate = headers["app-send-date"] ?? ""
        let originalType = headers["original-content-type"] ?? ""
        if sendDate.isEmpty || originalType.isEmpty { return rawBody }
        let key = md5Hex(sendDate + "1" + originalType)
        let iv = md5Hex(sendDate)
        let plain = aesDecryptHex(cipherHex: trimmed, keyHex: key, ivHex: iv)
        return plain.isEmpty ? rawBody : plain
    }

    // MARK: - Hex helpers

    private static func hexString<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        var result = ""
        for byte in bytes {
            result.append(String(format: "%02x", byte))
        }
        return result
    }

    public static func dataFromHex(_ hex: String) -> Data? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }
}
