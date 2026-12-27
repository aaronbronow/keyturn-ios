import Foundation

public enum ParsedQrPayload: Equatable, Sendable {
    case standardTotp(
        issuer: String,
        accountName: String,
        secretBase32: String,
        digits: Int,
        periodSeconds: Int64,
        algorithm: OtpAlgorithm
    )
    case keyturnRotating(
        label: String,
        issuer: String,
        secretBase32: String,
        epochKey: String,
        slot: Int,
        periodSeconds: Int64
    )
    case nodePairing(
        label: String,
        nodePubkey: String,
        relayWssUrl: String,
        pairingNonce: String,
        genesisBlockHash: String,
        directUrl: String?,
        certSha256: String?
    )
}

private struct RawNodePairingDTO: Decodable {
    let label: String?
    let node_pubkey: String
    let relay_wss_url: String
    let pairing_nonce: String
    let genesis_block_hash: String
    let direct_url: String?
    let cert_sha256: String?
}

public enum OtpUriParserError: LocalizedError {
    case invalidInput(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let msg): return msg
        }
    }
}

public enum OtpUriParser {
    public static func parse(_ raw: String) throws -> ParsedQrPayload {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") {
            guard let data = trimmed.data(using: .utf8) else {
                throw OtpUriParserError.invalidInput("Invalid UTF-8 pairing JSON")
            }
            let dto = try JSONDecoder().decode(RawNodePairingDTO.self, from: data)
            let fallback = "Node \(String(dto.genesis_block_hash.prefix(8)))"
            let label = (dto.label?.isEmpty == false) ? dto.label! : fallback
            return .nodePairing(
                label: label,
                nodePubkey: dto.node_pubkey,
                relayWssUrl: dto.relay_wss_url,
                pairingNonce: dto.pairing_nonce,
                genesisBlockHash: dto.genesis_block_hash,
                directUrl: dto.direct_url,
                certSha256: dto.cert_sha256
            )
        }

        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased() else {
            throw OtpUriParserError.invalidInput("Unsupported QR format")
        }

        var params = [String: String]()
        for item in components.queryItems ?? [] {
            params[item.name] = item.value ?? ""
        }

        switch scheme {
        case "otpauth":
            guard components.host?.lowercased() == "totp" else {
                throw OtpUriParserError.invalidInput("Only otpauth://totp is supported")
            }
            guard let secret = params["secret"], !secret.isEmpty else {
                throw OtpUriParserError.invalidInput("Missing secret in otpauth URI")
            }
            let rawPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let decodedPath = rawPath.removingPercentEncoding ?? rawPath
            let pathIssuer: String
            let accountName: String
            if let colonIdx = decodedPath.firstIndex(of: ":") {
                pathIssuer = decodedPath[..<colonIdx].trimmingCharacters(in: .whitespaces)
                accountName = decodedPath[decodedPath.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
            } else {
                pathIssuer = ""
                accountName = decodedPath.trimmingCharacters(in: .whitespaces)
            }

            let paramIssuer = params["issuer"]?.trimmingCharacters(in: .whitespaces)
            let issuer = (paramIssuer?.isEmpty == false)
                ? paramIssuer!
                : (pathIssuer.isEmpty ? "Account" : pathIssuer)
            let digits = min(8, max(6, Int(params["digits"] ?? "") ?? 6))
            let period = max(Int64(10), Int64(params["period"] ?? "") ?? 30)
            let algo: OtpAlgorithm
            switch params["algorithm"]?.uppercased() {
            case "SHA256": algo = .sha256
            case "SHA512": algo = .sha512
            default: algo = .sha1
            }

            return .standardTotp(
                issuer: issuer,
                accountName: accountName.isEmpty ? issuer : accountName,
                secretBase32: secret.uppercased(),
                digits: digits,
                periodSeconds: period,
                algorithm: algo
            )

        case "keyturn":
            guard let secret = params["secret"], !secret.isEmpty else {
                throw OtpUriParserError.invalidInput("Missing secret in keyturn URI")
            }
            guard let epochKey = params["epoch_key"], !epochKey.isEmpty else {
                throw OtpUriParserError.invalidInput("Missing epoch_key in keyturn URI")
            }
            guard let slotStr = params["slot"], let slot = Int(slotStr) else {
                throw OtpUriParserError.invalidInput("Missing numeric slot in keyturn URI")
            }
            let label = (params["label"]?.isEmpty == false) ? params["label"]! : "Slot \(slot)"
            let issuer = (params["issuer"]?.isEmpty == false) ? params["issuer"]! : "Keyturn"
            let period = max(Int64(10), Int64(params["period"] ?? "") ?? 30)
            return .keyturnRotating(
                label: label,
                issuer: issuer,
                secretBase32: secret.uppercased(),
                epochKey: epochKey,
                slot: slot,
                periodSeconds: period
            )

        default:
            throw OtpUriParserError.invalidInput("Unsupported QR format: \(scheme)")
        }
    }
}
