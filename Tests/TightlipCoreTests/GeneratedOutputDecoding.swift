import Foundation

/// Metadata and encoded payloads extracted from one generated property in `Secrets`.
struct DecodedPropertyMetadata: Equatable {
    let seed: UInt64
    let inc: UInt64
    let mix: UInt64
    let m1: UInt64
    let m2: UInt64
    let variant: Int
    let rot: Int
    let words: [UInt64]
    let byteCount: Int
}

/// Extracts the encoded words and per-property decoding parameters from generated Swift
/// and reconstructs the original string. Mirrors the generated getter emitted by
/// ``renderSecretsEnum(_:environment:access:)``.
func decodeGeneratedProperty(_ out: String, propertyName: String) throws -> String {
    let body = try propertyBody(in: out, propertyName: propertyName)
    let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == "\"\"" {
        return ""
    }

    let meta = try parsePropertyMetadata(fromBody: body)
    var state = meta.seed
    var bytes: [UInt8] = []
    bytes.reserveCapacity(meta.byteCount)

    for encoded in meta.words {
        state &+= meta.inc
        var z = state
        z = (z ^ (z >> 30)) &* meta.m1
        z = (z ^ (z >> 27)) &* meta.m2
        let ks = z ^ (z >> 31)

        var w: UInt64
        switch meta.variant {
        case 0:
            w = (encoded ^ ks) &- meta.mix
        case 1:
            let u = encoded &- ks
            w = ((u >> meta.rot) | (u << (64 - meta.rot))) ^ meta.mix
        case 2:
            w = ((encoded ^ meta.mix) &- ks).byteSwapped
        default:
            throw Failure.unknownVariant(meta.variant)
        }

        for _ in 0..<8 {
            if bytes.count == meta.byteCount { break }
            bytes.append(UInt8(truncatingIfNeeded: w))
            w >>= 8
        }
    }
    return String(decoding: bytes, as: UTF8.self)
}

func extractPropertyMetadata(_ out: String, propertyName: String) throws -> DecodedPropertyMetadata {
    let body = try propertyBody(in: out, propertyName: propertyName)
    return try parsePropertyMetadata(fromBody: body)
}

private func propertyBody(in out: String, propertyName: String) throws -> String {
    let lines = out.components(separatedBy: "\n")
    let signatures = [
        "    static var \(propertyName): Swift.String {",
        "    package static var \(propertyName): Swift.String {",
        "    public static var \(propertyName): Swift.String {",
    ]
    guard let headerIndex = lines.firstIndex(where: { signatures.contains($0) }) else {
        throw Failure.propertyNotFound(propertyName)
    }
    guard let endIndex = lines[(headerIndex + 1)...].firstIndex(where: { $0 == "    }" }) else {
        throw Failure.malformedPropertyBlock(propertyName)
    }
    return lines[(headerIndex + 1)..<endIndex].joined(separator: "\n")
}

private func parsePropertyMetadata(fromBody body: String) throws -> DecodedPropertyMetadata {
    let lines = body.components(separatedBy: "\n")

    guard
        let stateHeaderIdx = lines.firstIndex(where: { $0.contains("var state: Swift.UInt64 =") }),
        stateHeaderIdx + 1 < lines.count
    else {
        throw Failure.missingField("state")
    }
    let seed = try firstHex64(in: lines[stateHeaderIdx + 1], field: "seed")

    guard let wordsLine = lines.first(where: { $0.contains("let words: [Swift.UInt64] = [") }) else {
        throw Failure.missingField("words")
    }
    let words = try allHex64(in: wordsLine)
    guard !words.isEmpty else { throw Failure.missingField("words") }

    guard let capLine = lines.first(where: { $0.contains("bytes.reserveCapacity(") }) else {
        throw Failure.missingField("reserveCapacity")
    }
    let byteCount = try firstDecimalInt(after: "bytes.reserveCapacity(", in: capLine)

    guard let incLine = lines.first(where: { $0.contains("state &+= ") }) else {
        throw Failure.missingField("inc")
    }
    let inc = try firstHex64(in: incLine, field: "inc")

    guard let m1Line = lines.first(where: { $0.contains("(z ^ (z >> 30)) &* ") }) else {
        throw Failure.missingField("m1")
    }
    let m1 = try firstHex64(in: m1Line, field: "m1")

    guard let m2Line = lines.first(where: { $0.contains("(z ^ (z >> 27)) &* ") }) else {
        throw Failure.missingField("m2")
    }
    let m2 = try firstHex64(in: m2Line, field: "m2")

    let variant: Int
    let rot: Int
    let mix: UInt64
    if let line = lines.first(where: { $0.contains("var w = (encoded ^ ks) &- ") }) {
        variant = 0
        rot = 0
        mix = try firstHex64(in: line, field: "mix")
    } else if let line = lines.first(where: { $0.contains("var w = ((u >> ") }) {
        variant = 1
        rot = try firstDecimalInt(after: "var w = ((u >> ", in: line)
        mix = try firstHex64(in: line, field: "mix")
    } else if let line = lines.first(where: { $0.contains("var w = ((encoded ^ ") && $0.contains(".byteSwapped") }) {
        variant = 2
        rot = 0
        mix = try firstHex64(in: line, field: "mix")
    } else {
        throw Failure.missingField("unmask")
    }

    return DecodedPropertyMetadata(
        seed: seed,
        inc: inc,
        mix: mix,
        m1: m1,
        m2: m2,
        variant: variant,
        rot: rot,
        words: words,
        byteCount: byteCount
    )
}

private func allHex64(in line: String) throws -> [UInt64] {
    var result: [UInt64] = []
    var searchStart = line.startIndex
    while let range = line.range(of: "0x", range: searchStart..<line.endIndex) {
        let hexStart = range.upperBound
        var hexEnd = hexStart
        while hexEnd < line.endIndex, line[hexEnd].isHexDigit {
            hexEnd = line.index(after: hexEnd)
        }
        let token = String(line[hexStart..<hexEnd])
        guard !token.isEmpty, let value = UInt64(token, radix: 16) else {
            throw Failure.badHex(token)
        }
        result.append(value)
        searchStart = hexEnd
    }
    return result
}

private func firstHex64(in line: String, field: String) throws -> UInt64 {
    guard let value = try allHex64(in: line).first else {
        throw Failure.missingField(field)
    }
    return value
}

private func firstDecimalInt(after needle: String, in line: String) throws -> Int {
    guard let range = line.range(of: needle) else {
        throw Failure.missingField(needle)
    }
    var end = range.upperBound
    while end < line.endIndex, line[end].isNumber {
        end = line.index(after: end)
    }
    guard let value = Int(line[range.upperBound..<end]) else {
        throw Failure.missingField(needle)
    }
    return value
}

private enum Failure: Error {
    case propertyNotFound(String)
    case malformedPropertyBlock(String)
    case missingField(String)
    case badHex(String)
    case unknownVariant(Int)
}
