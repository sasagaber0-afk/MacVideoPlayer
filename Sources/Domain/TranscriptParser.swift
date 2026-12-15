import Foundation

public enum TranscriptParseError: Error, LocalizedError, Sendable, Equatable {
    case unsupportedFormat(String)
    case unsupportedEncoding
    case emptyTranscript

    public var errorDescription: String? {
        switch self {
        case let .unsupportedFormat(ext):
            return "Unsupported transcript format '\(ext)'. Supported formats: TXT, SRT, WebVTT, ASS, SSA."
        case .unsupportedEncoding:
            return "Could not decode transcript file as UTF-8 text. Convert the file to UTF-8 and try again."
        case .emptyTranscript:
            return "The transcript file does not contain any readable text or cues."
        }
    }
}

public enum TranscriptParser {
    private static let inlineTagRegex = try! NSRegularExpression(
        pattern: #"</?(?:i|b|u|s|ruby|rt|c(?:\.[^>\s]+)?|font(?:\s+[^>]*)?|v(?:\s+[^>]*)?|lang(?:\s+[^>]*)?)>|<[0-9]{1,3}:[0-9]{2}(?::[0-9]{2})?(?:[.,][0-9]{1,3})?>"#,
        options: [.caseInsensitive]
    )

    public static func detectFormat(for url: URL) throws -> TranscriptFormat {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "txt", "text": return .txt
        case "srt": return .srt
        case "vtt", "webvtt": return .vtt
        case "ass": return .ass
        case "ssa": return .ssa
        default:
            throw TranscriptParseError.unsupportedFormat(ext.isEmpty ? "(none)" : ext)
        }
    }

    public static func parse(
        data: Data,
        fileExtension: String,
        transcriptID: UUID,
        mediaItemID: UUID
    ) throws -> TranscriptImportResult {
        guard !data.isEmpty else {
            throw TranscriptParseError.emptyTranscript
        }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw TranscriptParseError.unsupportedEncoding
        }

        let ext = fileExtension.lowercased()
        let format: TranscriptFormat
        switch ext {
        case "txt", "text": format = .txt
        case "srt": format = .srt
        case "vtt", "webvtt": format = .vtt
        case "ass": format = .ass
        case "ssa": format = .ssa
        default:
            throw TranscriptParseError.unsupportedFormat(ext.isEmpty ? "(none)" : ext)
        }

        return try parse(text: text, format: format, transcriptID: transcriptID, mediaItemID: mediaItemID)
    }

    public static func parse(
        text rawText: String,
        format: TranscriptFormat,
        transcriptID: UUID,
        mediaItemID: UUID
    ) throws -> TranscriptImportResult {
        var normalized = rawText
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        normalized = normalized
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let result: TranscriptImportResult
        switch format {
        case .txt, .manual:
            result = try parsePlainText(normalized, format: format, transcriptID: transcriptID, mediaItemID: mediaItemID)
        case .srt:
            result = try parseSRT(normalized, transcriptID: transcriptID, mediaItemID: mediaItemID)
        case .vtt:
            result = try parseWebVTT(normalized, transcriptID: transcriptID, mediaItemID: mediaItemID)
        case .ass, .ssa:
            result = try parseASS(normalized, format: format, transcriptID: transcriptID, mediaItemID: mediaItemID)
        }

        guard !result.segments.isEmpty else {
            throw TranscriptParseError.emptyTranscript
        }
        return result
    }

    // MARK: - Plain Text (Strictly Untimed)

    private static func parsePlainText(
        _ text: String,
        format: TranscriptFormat,
        transcriptID: UUID,
        mediaItemID: UUID
    ) throws -> TranscriptImportResult {
        let blocks = text.components(separatedBy: "\n\n")
        var chunks: [String] = []

        if blocks.count > 1 {
            for block in blocks {
                let cleanedLines = block
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if !cleanedLines.isEmpty {
                    chunks.append(cleanedLines.joined(separator: "\n"))
                }
            }
        } else {
            chunks = text
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }

        guard !chunks.isEmpty else {
            throw TranscriptParseError.emptyTranscript
        }

        let now = Date()
        let segments = chunks.enumerated().map { idx, chunk in
            TranscriptSegment(
                transcriptID: transcriptID,
                mediaItemID: mediaItemID,
                sortOrder: idx,
                startSec: nil,
                endSec: nil,
                text: chunk,
                createdAt: now,
                updatedAt: now
            )
        }
        let diag = TranscriptImportDiagnostic(
            severity: .info,
            message: "Imported plain UTF-8 text without timestamps (\(segments.count) untimed segment(s)). Timing is not guessed; add timestamps manually if desired."
        )
        return TranscriptImportResult(format: format, segments: segments, diagnostics: [diag])
    }

    // MARK: - SRT

    private static func parseSRT(
        _ text: String,
        transcriptID: UUID,
        mediaItemID: UUID
    ) throws -> TranscriptImportResult {
        let lines = text.components(separatedBy: "\n")
        var diagnostics: [TranscriptImportDiagnostic] = []
        var segments: [TranscriptSegment] = []
        let now = Date()

        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                i += 1
                continue
            }

            let blockStartLine = i + 1
            var timingLineIdx = i

            if !lines[i].contains("-->") {
                if i + 1 < lines.count && lines[i + 1].contains("-->") {
                    timingLineIdx = i + 1
                } else {
                    diagnostics.append(
                        TranscriptImportDiagnostic(
                            severity: .warning,
                            lineNumber: blockStartLine,
                            message: "Ignored malformed SRT block without '-->' timing separator."
                        )
                    )
                    while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        i += 1
                    }
                    continue
                }
            }

            let timingLine = lines[timingLineIdx]
            let parsedTiming = parseTimingLine(timingLine, isVTT: false, lineNumber: timingLineIdx + 1, diagnostics: &diagnostics)
            i = timingLineIdx + 1

            var bodyLines: [String] = []
            while i < lines.count {
                let raw = lines[i]
                if raw.trimmingCharacters(in: .whitespaces).isEmpty {
                    break
                }
                bodyLines.append(raw)
                i += 1
            }

            let cleanText = sanitizeCaptionText(bodyLines.joined(separator: "\n"))
            if cleanText.isEmpty {
                diagnostics.append(
                    TranscriptImportDiagnostic(
                        severity: .warning,
                        lineNumber: timingLineIdx + 1,
                        message: "Skipped empty SRT cue."
                    )
                )
                continue
            }

            guard let parsedTiming else {
                // Preserve meaningful text as untimed rather than silently dropping it
                segments.append(
                    TranscriptSegment(
                        transcriptID: transcriptID,
                        mediaItemID: mediaItemID,
                        sortOrder: segments.count,
                        startSec: nil,
                        endSec: nil,
                        text: cleanText,
                        createdAt: now,
                        updatedAt: now
                    )
                )
                continue
            }

            segments.append(
                TranscriptSegment(
                    transcriptID: transcriptID,
                    mediaItemID: mediaItemID,
                    sortOrder: segments.count,
                    startSec: parsedTiming.start,
                    endSec: parsedTiming.end,
                    text: cleanText,
                    createdAt: now,
                    updatedAt: now
                )
            )
        }

        appendTemporalDiagnostics(segments: segments, diagnostics: &diagnostics)
        return TranscriptImportResult(format: .srt, segments: segments, diagnostics: diagnostics)
    }

    // MARK: - WebVTT

    private static func parseWebVTT(
        _ text: String,
        transcriptID: UUID,
        mediaItemID: UUID
    ) throws -> TranscriptImportResult {
        let lines = text.components(separatedBy: "\n")
        var diagnostics: [TranscriptImportDiagnostic] = []
        var segments: [TranscriptSegment] = []
        let now = Date()

        var i = 0
        while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
            i += 1
        }
        guard i < lines.count else {
            throw TranscriptParseError.emptyTranscript
        }

        let header = lines[i].trimmingCharacters(in: .whitespaces)
        if !header.hasPrefix("WEBVTT") {
            diagnostics.append(
                TranscriptImportDiagnostic(
                    severity: .warning,
                    lineNumber: i + 1,
                    message: "Missing standard 'WEBVTT' header; attempting best-effort WebVTT cue parsing."
                )
            )
        } else {
            i += 1
            while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                i += 1
            }
        }

        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                i += 1
                continue
            }

            if trimmed.hasPrefix("NOTE") || trimmed.hasPrefix("STYLE") || trimmed.hasPrefix("REGION") {
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    i += 1
                }
                continue
            }

            let blockStartLine = i + 1
            var timingLineIdx = i
            if !lines[i].contains("-->") {
                if i + 1 < lines.count && lines[i + 1].contains("-->") {
                    timingLineIdx = i + 1
                } else {
                    diagnostics.append(
                        TranscriptImportDiagnostic(
                            severity: .warning,
                            lineNumber: blockStartLine,
                            message: "Ignored malformed WebVTT block without '-->' timing separator."
                        )
                    )
                    while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        i += 1
                    }
                    continue
                }
            }

            let parsedTiming = parseTimingLine(lines[timingLineIdx], isVTT: true, lineNumber: timingLineIdx + 1, diagnostics: &diagnostics)
            i = timingLineIdx + 1

            var bodyLines: [String] = []
            while i < lines.count {
                let raw = lines[i]
                if raw.trimmingCharacters(in: .whitespaces).isEmpty {
                    break
                }
                bodyLines.append(raw)
                i += 1
            }

            let cleanText = sanitizeCaptionText(bodyLines.joined(separator: "\n"))
            if cleanText.isEmpty {
                diagnostics.append(
                    TranscriptImportDiagnostic(
                        severity: .warning,
                        lineNumber: timingLineIdx + 1,
                        message: "Skipped empty WebVTT cue."
                    )
                )
                continue
            }

            segments.append(
                TranscriptSegment(
                    transcriptID: transcriptID,
                    mediaItemID: mediaItemID,
                    sortOrder: segments.count,
                    startSec: parsedTiming?.start,
                    endSec: parsedTiming?.end,
                    text: cleanText,
                    createdAt: now,
                    updatedAt: now
                )
            )
        }

        appendTemporalDiagnostics(segments: segments, diagnostics: &diagnostics)
        return TranscriptImportResult(format: .vtt, segments: segments, diagnostics: diagnostics)
    }

    // MARK: - ASS / SSA

    private static func parseASS(
        _ text: String,
        format: TranscriptFormat,
        transcriptID: UUID,
        mediaItemID: UUID
    ) throws -> TranscriptImportResult {
        let lines = text.components(separatedBy: "\n")
        var diagnostics: [TranscriptImportDiagnostic] = []
        var segments: [TranscriptSegment] = []
        let now = Date()

        var inEvents = false
        var columns: [String] = ["Layer", "Start", "End", "Style", "Name", "MarginL", "MarginR", "MarginV", "Effect", "Text"]

        for (lineIdx, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                inEvents = trimmed.caseInsensitiveCompare("[Events]") == .orderedSame
                continue
            }
            guard inEvents else { continue }

            if trimmed.lowercased().hasPrefix("format:") {
                let list = String(trimmed.dropFirst("format:".count))
                columns = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                continue
            }

            if trimmed.lowercased().hasPrefix("dialogue:") {
                let payload = String(trimmed.dropFirst("dialogue:".count)).trimmingCharacters(in: .whitespaces)
                let fields = splitASSFields(payload, expectedColumnCount: columns.count)
                let startIdx = columns.firstIndex { $0.caseInsensitiveCompare("Start") == .orderedSame } ?? 1
                let endIdx = columns.firstIndex { $0.caseInsensitiveCompare("End") == .orderedSame } ?? 2
                let textIdx = columns.firstIndex { $0.caseInsensitiveCompare("Text") == .orderedSame } ?? max(0, columns.count - 1)

                guard fields.indices.contains(startIdx),
                      fields.indices.contains(endIdx),
                      fields.indices.contains(textIdx) else {
                    diagnostics.append(
                        TranscriptImportDiagnostic(
                            severity: .warning,
                            lineNumber: lineIdx + 1,
                            message: "Malformed ASS/SSA Dialogue line."
                        )
                    )
                    continue
                }

                let startSec = parseASSTimecode(fields[startIdx])
                let endSecRaw = parseASSTimecode(fields[endIdx])
                var validEnd: Double? = endSecRaw
                if let s = startSec, let e = endSecRaw, e < s {
                    diagnostics.append(
                        TranscriptImportDiagnostic(
                            severity: .warning,
                            lineNumber: lineIdx + 1,
                            message: "ASS cue has end time earlier than start time; cleared invalid end timestamp."
                        )
                    )
                    validEnd = nil
                }

                let rawDialogue = fields[textIdx]
                    .replacingOccurrences(of: "\\N", with: "\n")
                    .replacingOccurrences(of: "\\n", with: "\n")
                    .replacingOccurrences(of: "\\h", with: " ")
                let strippedOverrides = stripASSOverrideBraces(rawDialogue)
                let cleaned = sanitizeCaptionText(strippedOverrides)
                if cleaned.isEmpty { continue }

                segments.append(
                    TranscriptSegment(
                        transcriptID: transcriptID,
                        mediaItemID: mediaItemID,
                        sortOrder: segments.count,
                        startSec: startSec,
                        endSec: validEnd,
                        text: cleaned,
                        createdAt: now,
                        updatedAt: now
                    )
                )
            }
        }

        appendTemporalDiagnostics(segments: segments, diagnostics: &diagnostics)
        return TranscriptImportResult(format: format, segments: segments, diagnostics: diagnostics)
    }

    // MARK: - Helpers

    private static func parseTimingLine(
        _ line: String,
        isVTT: Bool,
        lineNumber: Int,
        diagnostics: inout [TranscriptImportDiagnostic]
    ) -> (start: Double, end: Double?)? {
        guard let arrowRange = line.range(of: "-->") else { return nil }
        let leftRaw = String(line[..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let rightRawFull = String(line[arrowRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        let rightTokens = rightRawFull.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard let rightToken = rightTokens.first else {
            diagnostics.append(
                TranscriptImportDiagnostic(severity: .warning, lineNumber: lineNumber, message: "Missing end timestamp in cue.")
            )
            return nil
        }

        guard let start = parseTimecode(leftRaw, isVTT: isVTT) else {
            diagnostics.append(
                TranscriptImportDiagnostic(severity: .warning, lineNumber: lineNumber, message: "Invalid start timestamp '\(leftRaw)'.")
            )
            return nil
        }

        guard let end = parseTimecode(String(rightToken), isVTT: isVTT) else {
            diagnostics.append(
                TranscriptImportDiagnostic(severity: .warning, lineNumber: lineNumber, message: "Invalid end timestamp '\(rightToken)'; imported start timing only.")
            )
            return (start, nil)
        }

        if end < start {
            diagnostics.append(
                TranscriptImportDiagnostic(severity: .warning, lineNumber: lineNumber, message: "Reversed cue timestamps (\(leftRaw) --> \(rightToken)); kept start time and cleared invalid end time.")
            )
            return (start, nil)
        }
        return (start, end)
    }

    public static func parseTimecode(_ token: String, isVTT: Bool = false) -> Double? {
        let trimmed = token.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else { return nil }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        let secParts = normalized.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let hms = String(secParts[0])
        var frac = 0.0
        if secParts.count == 2 {
            let fStr = String(secParts[1])
            guard !fStr.isEmpty, let fVal = Double("0.\(fStr)") else { return nil }
            frac = fVal
        }

        let comps = hms.split(separator: ":", omittingEmptySubsequences: false)
        switch comps.count {
        case 2:
            guard isVTT || comps[0].count <= 3,
                  let mm = Double(comps[0]), let ss = Double(comps[1]),
                  mm >= 0, ss >= 0, ss < 60 else { return nil }
            return mm * 60 + ss + frac
        case 3:
            guard let hh = Double(comps[0]), let mm = Double(comps[1]), let ss = Double(comps[2]),
                  hh >= 0, mm >= 0, mm < 60, ss >= 0, ss < 60 else { return nil }
            return hh * 3600 + mm * 60 + ss + frac
        default:
            return nil
        }
    }

    private static func parseASSTimecode(_ token: String) -> Double? {
        let trimmed = token.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("-") else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let hh = Double(parts[0]),
              let mm = Double(parts[1]),
              let ss = Double(parts[2]),
              hh >= 0, mm >= 0, mm < 60, ss >= 0, ss < 60 else {
            return nil
        }
        return hh * 3600 + mm * 60 + ss
    }

    /// Strips known inline caption formatting tags (`<i>`, `<b>`, `<c.cls>`, `<00:01:02.000>`, etc.)
    /// while preserving literal mathematical/clinical `<` and `>` characters such as `eGFR < 60` or `K+ > 5.5`.
    public static func sanitizeCaptionText(_ raw: String) -> String {
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        let stripped = inlineTagRegex.stringByReplacingMatches(in: raw, range: range, withTemplate: "")
        return stripped
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitASSFields(_ payload: String, expectedColumnCount: Int) -> [String] {
        guard expectedColumnCount > 1 else { return [payload] }
        var fields: [String] = []
        fields.reserveCapacity(expectedColumnCount)
        var currentStart = payload.startIndex
        var commaCount = 0
        var idx = payload.startIndex
        while idx < payload.endIndex && commaCount < expectedColumnCount - 1 {
            if payload[idx] == "," {
                fields.append(String(payload[currentStart..<idx]).trimmingCharacters(in: .whitespaces))
                commaCount += 1
                currentStart = payload.index(after: idx)
            }
            idx = payload.index(after: idx)
        }
        fields.append(String(payload[currentStart...]))
        return fields
    }

    private static func stripASSOverrideBraces(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        var depth = 0
        for ch in raw {
            if ch == "{" {
                depth += 1
            } else if ch == "}" {
                if depth > 0 { depth -= 1 }
            } else if depth == 0 {
                result.append(ch)
            }
        }
        return result
    }

    private static func appendTemporalDiagnostics(
        segments: [TranscriptSegment],
        diagnostics: inout [TranscriptImportDiagnostic]
    ) {
        let timed = segments.filter(\.isTimed)
        guard timed.count > 1 else { return }
        var overlapCount = 0
        var duplicateCount = 0
        let sorted = timed.sorted { lhs, rhs in
            let l = lhs.startSec ?? 0
            let r = rhs.startSec ?? 0
            if abs(l - r) > 0.0001 { return l < r }
            return lhs.sortOrder < rhs.sortOrder
        }
        for idx in 1..<sorted.count {
            let prev = sorted[idx - 1]
            let curr = sorted[idx]
            let prevStart = prev.startSec ?? 0
            let currStart = curr.startSec ?? 0
            if abs(currStart - prevStart) <= 0.001 {
                duplicateCount += 1
            } else if let prevEnd = prev.endSec, currStart < prevEnd - 0.001 {
                overlapCount += 1
            }
        }
        if overlapCount > 0 || duplicateCount > 0 {
            diagnostics.append(
                TranscriptImportDiagnostic(
                    severity: .info,
                    message: "Preserved \(overlapCount) overlapping and \(duplicateCount) duplicate-start cue(s) using deterministic sort order."
                )
            )
        }
    }
}
