import Foundation

struct CryptoVectors: Decodable {
    struct Hashes: Decodable {
        let input: String
        let md5: String
        let sha1: String
        let sha256: String
        let hmacKey: String
        let hmacSha256: String
    }

    struct Aes: Decodable {
        let plain: String
        let keyHex: String
        let ivHex: String
        let cipherHex: String
    }

    struct RequestVector: Decodable {
        let name: String
        let url: String
        let baseUri: String
        let region: String
        let tenantId: String
        let token: String
        let contentType: String?
        let body: String
        let timestampMs: Int64
        let expectedPath: String
        let expectedBody: String
        let expectedVerification: String
    }

    struct ResponseDecrypt: Decodable {
        let rawBody: String
        let sendDate: String
        let originalContentType: String
        let expectedPlain: String
    }

    let hashes: Hashes
    let aes: Aes
    let requests: [RequestVector]
    let responseDecrypt: ResponseDecrypt
}

@main
struct VerifySaicCrypto {
    static func main() throws {
        var passed = 0
        var failed = 0

        func expectEqual(_ label: String, _ actual: String, _ expected: String) {
            if actual == expected {
                passed += 1
            } else {
                failed += 1
                fputs("FAIL [\(label)]:\n  actual:   \(actual)\n  expected: \(expected)\n", stderr)
            }
        }

        let vectorPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "tests/saic-crypto-vectors.json"
        let data = try Data(contentsOf: URL(fileURLWithPath: vectorPath))
        let vectors = try JSONDecoder().decode(CryptoVectors.self, from: data)

        expectEqual("hashes.md5", MgtSaicCrypto.md5Hex(vectors.hashes.input), vectors.hashes.md5)
        expectEqual("hashes.sha1", MgtSaicCrypto.sha1Hex(vectors.hashes.input), vectors.hashes.sha1)
        expectEqual("hashes.sha256", MgtSaicCrypto.sha256Hex(vectors.hashes.input), vectors.hashes.sha256)
        expectEqual(
            "hashes.hmacSha256",
            MgtSaicCrypto.hmacSha256Hex(key: vectors.hashes.hmacKey, message: vectors.hashes.input),
            vectors.hashes.hmacSha256
        )

        let enc = MgtSaicCrypto.aesEncryptHex(plain: vectors.aes.plain, keyHex: vectors.aes.keyHex, ivHex: vectors.aes.ivHex)
        expectEqual("aes.encrypt", enc, vectors.aes.cipherHex)
        let dec = MgtSaicCrypto.aesDecryptHex(cipherHex: enc, keyHex: vectors.aes.keyHex, ivHex: vectors.aes.ivHex)
        expectEqual("aes.decrypt", dec, vectors.aes.plain)

        for req in vectors.requests {
            let signed = MgtSaicCrypto.signRequest(
                url: req.url,
                baseUri: req.baseUri,
                region: req.region,
                tenantId: req.tenantId,
                token: req.token,
                contentType: req.contentType,
                body: req.body.isEmpty ? nil : req.body,
                timestampMs: req.timestampMs
            )
            expectEqual("req.\(req.name).path", signed.path, req.expectedPath)
            expectEqual("req.\(req.name).body", signed.body, req.expectedBody)
            expectEqual(
                "req.\(req.name).verification",
                signed.headers["APP-VERIFICATION-STRING"] ?? "",
                req.expectedVerification
            )
        }

        let decryptedResp = MgtSaicCrypto.decryptResponseBody(
            rawBody: vectors.responseDecrypt.rawBody,
            headers: [
                "app-send-date": vectors.responseDecrypt.sendDate,
                "original-content-type": vectors.responseDecrypt.originalContentType,
            ]
        )
        expectEqual("responseDecrypt", decryptedResp, vectors.responseDecrypt.expectedPlain)

        if failed > 0 {
            fputs("SAIC crypto parity FAILED: \(passed) passed, \(failed) failed\n", stderr)
            exit(1)
        }
        print("SAIC crypto parity OK: \(passed)/\(passed) checks passed")
    }
}
