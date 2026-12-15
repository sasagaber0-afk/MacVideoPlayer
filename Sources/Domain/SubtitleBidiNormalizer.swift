import Foundation

/// Explicit, reversible BiDi normalization for Arabic/English medical subtitles.
/// Never mutates original source files on disk; outputs a normalized temporary copy when needed.
public enum SubtitleBidiNormalizer {
    private static let rlm = "\u{200F}"
    private static let rle = "\u{202B}"
    private static let pdf = "\u{202C}"
    private static let lri = "\u{2066}"
    private static let pdi = "\u{2069}"

    public static func containsArabic(_ text: String) -> Bool {
        text.unicodeScalars.contains { ($0.value >= 0x0600 && $0.value <= 0x06FF) || ($0.value >= 0x0750 && $0.value <= 0x077F) || ($0.value >= 0xFB50 && $0.value <= 0xFDFF) || ($0.value >= 0xFE70 && $0.value <= 0xFEFF) }
    }

    /// Wraps mixed comparison+number/unit tokens (e.g. `< 30 mg/g`, `>= 6.5%`, `130/80 mmHg`) in LRI..PDI
    /// when embedded inside an Arabic sentence so UAX #9 does not mirror `<` or `>` at RTL boundaries.
    public static func normalizeCueLine(_ line: String) -> String {
        guard containsArabic(line) else { return line }
        var out = line

        // Isolate:
        // 1) Mixed comparison expressions (e.g. "< 30 mg/g", ">= 6.5%", "< 130/80 mmHg")
        // 2) Latin terms with trailing parenthetical qualifiers (e.g. "CKD (Stage 3b)")
        //    so UAX #9 does not detach/mirror the closing ')' onto the wrong side of the token.
        if let regex = try? NSRegularExpression(
            pattern: #"(?:<=|>=|<|>)\s*\d+(?:[./]\d+)?(?:\s*[%a-zA-Z²³/]+)?|[A-Za-z][A-Za-z0-9./\-]*\s*\([A-Za-z0-9 .:/+\-]+\)"#
        ) {
            let ns = out as NSString
            let matches = regex.matches(in: out, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var mutable = out
                for m in matches.reversed() {
                    let range = Range(m.range, in: mutable)!
                    let token = String(mutable[range])
                    mutable.replaceSubrange(range, with: "\(lri)\(token)\(pdi)")
                }
                out = mutable
            }
        }

        // Anchor Arabic-dominant line with RLM if not already anchored
        if !out.hasPrefix(rlm) && !out.hasPrefix(rle) {
            out = rlm + out
        }
        return out
    }

    /// Normalizes an ASS/SSA or SRT/VTT file into a temporary cache file when Arabic text is present.
    /// Returns the original URL unchanged if no Arabic text is found or normalization is disabled.
    public static func normalizedSubtitleURLIfNeeded(for sourceURL: URL, enabled: Bool) -> URL {
        guard enabled,
              let raw = try? String(contentsOf: sourceURL, encoding: .utf8),
              containsArabic(raw) else {
            return sourceURL
        }

        let ext = sourceURL.pathExtension.lowercased()
        let transformed: String
        if ext == "ass" || ext == "ssa" {
            transformed = normalizeASS(raw)
        } else if ext == "srt" || ext == "vtt" {
            transformed = normalizeSRTOrVTT(raw)
        } else {
            return sourceURL
        }

        guard transformed != raw else { return sourceURL }
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("MacVideoPlayerSubCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let dest = cacheDir.appendingPathComponent("\(sourceURL.lastPathComponent).bidi.\(ext)")
        do {
            try transformed.write(to: dest, atomically: true, encoding: .utf8)
            return dest
        } catch {
            return sourceURL
        }
    }

    public static func normalizeSRTOrVTT(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        return lines.map { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "WEBVTT" || trimmed.contains("-->") || Int(trimmed) != nil {
                return line
            }
            return normalizeCueLine(line)
        }.joined(separator: "\n")
    }

    public static func normalizeASS(_ text: String) -> String {
        var outLines: [String] = []
        var inStylesSection = false
        var styleEncodingColumnIndex: Int?

        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()

            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                inStylesSection = (lower == "[v4+ styles]" || lower == "[v4 styles]")
                outLines.append(rawLine)
                continue
            }

            if inStylesSection && lower.hasPrefix("format:") {
                let formatBody = String(trimmed.dropFirst("format:".count))
                let columns = formatBody.split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespaces).lowercased()
                }
                styleEncodingColumnIndex = columns.firstIndex(of: "encoding")
                outLines.append(rawLine)
                continue
            }

            if inStylesSection && lower.hasPrefix("style:"),
               let encIdx = styleEncodingColumnIndex {
                let hasCR = rawLine.hasSuffix("\r")
                let clean = hasCR ? String(rawLine.dropLast()) : rawLine
                if let colonIdx = clean.firstIndex(of: ":") {
                    let prefix = String(clean[...colonIdx])
                    let body = String(clean[clean.index(after: colonIdx)...])
                    var parts = body.components(separatedBy: ",")
                    if encIdx < parts.count {
                        let encVal = parts[encIdx].trimmingCharacters(in: .whitespaces)
                        // ASS Encoding 0/1 forces FRIBIDI_PAR_LTR in libass (ignoring RLM).
                        // Encoding -1 selects FRIBIDI_PAR_ON (Unicode UAX #9 per-line auto-direction)
                        // while preserving UTF-8 HarfBuzz shaping for Arabic and LTR for pure-English styles.
                        if encVal == "0" || encVal == "1" {
                            let leadingSpace = parts[encIdx].prefix { $0 == " " }
                            parts[encIdx] = "\(leadingSpace)-1"
                            outLines.append(prefix + parts.joined(separator: ",") + (hasCR ? "\r" : ""))
                            continue
                        }
                    }
                }
            }

            if lower.hasPrefix("dialogue:") {
                // Anchor each \N segment with RLM + LRI/PDI while preserving UTF-8 text.
                var commaCount = 0
                var splitIdx: String.Index?
                for idx in rawLine.indices {
                    if rawLine[idx] == "," {
                        commaCount += 1
                        if commaCount == 9 {
                            splitIdx = rawLine.index(after: idx)
                            break
                        }
                    }
                }
                if let splitIdx {
                    let prefix = String(rawLine[..<splitIdx])
                    let payload = String(rawLine[splitIdx...])
                    if containsArabic(payload) {
                        let normalizedSegments = payload
                            .components(separatedBy: "\\N")
                            .map { normalizeCueLine($0) }
                            .joined(separator: "\\N")
                        outLines.append(prefix + normalizedSegments)
                        continue
                    }
                }
            }

            outLines.append(rawLine)
        }
        return outLines.joined(separator: "\n")
    }
}
