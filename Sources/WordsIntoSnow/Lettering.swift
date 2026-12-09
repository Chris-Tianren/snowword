import AppKit
import CoreText

enum SubmissionError: LocalizedError {
    case blank, tooLong, invalidRows, tooWide, unsupported, fontMissing

    var errorDescription: String? {
        switch self {
        case .blank: return "Enter some text."
        case .tooLong: return "Maximum \(Lettering.maximumCharacters) characters."
        case .invalidRows: return "Use up to \(Lettering.maximumRows) lines with no blank lines."
        case .tooWide: return "The text is too wide. Try a shorter line."
        case .unsupported: return "Some characters cannot be turned into snow."
        case .fontMissing: return "Could not load the Caveat font."
        }
    }
}

struct SnowWord {
    let masks: [SnowMask]
    let row: Int
}

struct Lettering {
    static let maximumCharacters = 50
    static let maximumRows = 4
    static let introductionTitle = "SnowWord"
    private static let minimumFontSize: CGFloat = 36

    private struct Layout {
        let rows: [[Word]]
        let rowBounds: [CGRect]
        let totalHeight: CGFloat
        let wordGap: CGFloat
        let verticalGap: CGFloat
        let scale: CGFloat
    }

    private struct Word {
        let paths: [SnowMask.Outline]
        let bounds: CGRect
    }

    private struct Glyph {
        var path: CGPath
        let character: Character
        let range: NSRange
    }

    private let caveat: CGFont?

    init() {
        let packaged = Bundle.main.url(forResource: "Caveat", withExtension: "ttf", subdirectory: "Fonts")
        let url = packaged ?? Bundle.module.url(forResource: "Caveat", withExtension: "ttf", subdirectory: "Fonts")
        caveat = url.flatMap { CGDataProvider(url: $0 as CFURL) }.flatMap { CGFont($0) }
    }

    static func checkedText(_ rawText: String) throws -> String {
        guard rawText.count <= maximumCharacters else { throw SubmissionError.tooLong }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SubmissionError.blank }
        let rows = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard rows.count <= maximumRows,
              rows.allSatisfy({ $0.contains(where: { !$0.isWhitespace }) }) else {
            throw SubmissionError.invalidRows
        }
        return text
    }

    func validate(_ rawText: String, available: CGSize, heightLimit: CGFloat) throws {
        _ = try plan(for: rawText, available: available, heightLimit: heightLimit)
    }

    private func plan(for rawText: String, available: CGSize, heightLimit: CGFloat,
                      introduction: Bool = false) throws -> Layout {
        let text = try Self.checkedText(rawText)
        guard let caveat else { throw SubmissionError.fontMissing }
        let size: CGFloat = 244
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontVariationAttribute: [0x77676874: 650]
        ] as CFDictionary)
        let font = CTFontCreateWithGraphicsFont(caveat, size, nil, descriptor)
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let columnLimit = available.width * 0.91
        let rowLimit = min(486, available.height * 0.55, heightLimit)
        guard columnLimit > 1, rowLimit > 0 else { throw SubmissionError.tooWide }

        func words(in token: Substring, glyphOffset: Int = 0) throws -> [Word] {
            let string = String(token)
            let value = NSAttributedString(string: string, attributes: attributes)
            let line = CTLineCreateWithAttributedString(value)
            let maximumWidth = (columnLimit - 1) * size / Self.minimumFontSize
            let chunks: [String]
            if CTLineGetTypographicBounds(line, nil, nil, nil) > maximumWidth {
                let typesetter = CTTypesetterCreateWithAttributedString(value)
                let nsString = string as NSString
                var parts: [String] = []
                var offset = 0
                while offset < nsString.length {
                    let proposed = CTTypesetterSuggestClusterBreak(typesetter, offset, maximumWidth * 0.96)
                    let range = nsString.rangeOfComposedCharacterSequences(for: NSRange(
                        location: offset, length: max(1, proposed)
                    ))
                    let end = NSMaxRange(range)
                    parts.append(nsString.substring(with: NSRange(location: offset, length: end - offset)))
                    offset = end
                }
                chunks = parts
            } else {
                chunks = [string]
            }
            return try chunks.map { chunk in
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: chunk, attributes: attributes))
                let outlines = joinedPaths(try paths(for: line, text: chunk), size: size,
                                           introduction: introduction, glyphOffset: glyphOffset)
                let bounds = outlines.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
                guard !bounds.isNull else { throw SubmissionError.unsupported }
                return Word(paths: outlines, bounds: bounds)
            }
        }

        let explicit: [[Word]]
        if introduction {
            let first = try words(in: text.prefix(4))
            let second = try words(in: text.dropFirst(4), glyphOffset: 4)
            explicit = [first + second]
        } else {
            explicit = try text.split(whereSeparator: \.isNewline).map { row in
                try row.split(whereSeparator: \.isWhitespace).flatMap { try words(in: $0) }
            }
        }
        let wordGap = size * (introduction ? 0.082 : 0.22)
        let verticalGap = size * 0.17
        func layout(_ rows: [[Word]]) -> Layout {
            let rowBounds = rows.map { $0.reduce(CGRect.null) { $0.union($1.bounds) } }
            let totalHeight = rowBounds.reduce(0) { $0 + $1.height } + CGFloat(rows.count - 1) * verticalGap
            let width = rows.map { Self.rowWidth($0, gap: wordGap) }.max() ?? 1
            let scale = min(1, (columnLimit - 1) / width, rowLimit / totalHeight)
            return Layout(rows: rows, rowBounds: rowBounds, totalHeight: totalHeight,
                          wordGap: wordGap, verticalGap: verticalGap, scale: scale)
        }

        var best = layout(explicit)
        if !introduction, explicit.count == 1, let line = explicit.first, line.count > 1,
           line.count == 2 || Self.rowWidth(line, gap: wordGap) > columnLimit {
            best = layout(Self.balanced(line, into: 2, gap: wordGap))
            let maximumRows = min(Self.maximumRows, line.count)
            if best.scale * size < 90, maximumRows > 2 {
                for count in 3...maximumRows {
                    let option = layout(Self.balanced(line, into: count, gap: wordGap))
                    if option.scale > best.scale { best = option }
                }
            }
        } else if explicit.count > 1 {
            var rows = explicit
            while rows.count < Self.maximumRows, best.scale * size < 90 {
                let candidates = rows.indices.filter { rows[$0].count > 1 }
                guard let widest = candidates.max(by: {
                    Self.rowWidth(rows[$0], gap: wordGap) < Self.rowWidth(rows[$1], gap: wordGap)
                }) else { break }
                rows.replaceSubrange(widest...widest, with: Self.balanced(rows[widest], into: 2, gap: wordGap))
                let option = layout(rows)
                if option.scale > best.scale { best = option }
            }
        }
        guard best.scale * size >= Self.minimumFontSize else { throw SubmissionError.tooWide }
        return best
    }

    private static func rowWidth(_ row: [Word], gap: CGFloat) -> CGFloat {
        row.reduce(0) { $0 + $1.bounds.width } + CGFloat(max(0, row.count - 1)) * gap
    }

    private static func balanced(_ line: [Word], into rows: Int, gap: CGFloat) -> [[Word]] {
        // Choose contiguous word breaks that minimize the widest line.
        var widths: [CGFloat] = [0]
        for word in line { widths.append(widths[widths.count - 1] + word.bounds.width + gap) }
        var widthsByBreak = Array(repeating: Array(repeating: CGFloat.infinity, count: widths.count),
                                  count: rows + 1)
        var breaks = Array(repeating: Array(repeating: 0, count: widths.count), count: rows + 1)
        widthsByBreak[0][0] = 0
        for count in 1...rows {
            for end in count...line.count {
                for start in (count - 1)..<end {
                    let rowWidth = widths[end] - widths[start] - gap
                    let widest = max(widthsByBreak[count - 1][start], rowWidth)
                    if widest < widthsByBreak[count][end] {
                        widthsByBreak[count][end] = widest
                        breaks[count][end] = start
                    }
                }
            }
        }
        var end = line.count
        var result: [[Word]] = []
        for count in (1...rows).reversed() {
            let start = breaks[count][end]
            result.append(Array(line[start..<end]))
            end = start
        }
        return result.reversed()
    }

    func makeLayout(for rawText: String, available: CGSize, heightLimit: CGFloat = .infinity) throws -> [SnowWord] {
        place(try plan(for: rawText, available: available, heightLimit: heightLimit))
    }

    func makeIntroduction(available: CGSize, heightLimit: CGFloat = .infinity) throws -> [SnowWord] {
        place(try plan(for: Self.introductionTitle, available: available, heightLimit: heightLimit,
                       introduction: true))
    }

    private func place(_ plan: Layout) -> [SnowWord] {
        let rows = plan.rows
        let rowBounds = plan.rowBounds
        let totalHeight = plan.totalHeight
        let wordGap = plan.wordGap
        let verticalGap = plan.verticalGap
        let scale = plan.scale
        var top = totalHeight / 2
        var result: [SnowWord] = []
        for (index, row) in rows.enumerated() {
            var x = -Self.rowWidth(row, gap: wordGap) / 2
            let baseline = top - rowBounds[index].maxY
            for word in row {
                let placed = word.paths.compactMap { outline -> SnowMask.Outline? in
                    var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                      tx: (x - word.bounds.minX) * scale,
                                                      ty: baseline * scale)
                    return outline.path.copy(using: &transform).map {
                        SnowMask.Outline(path: $0, glyph: outline.glyph)
                    }
                }
                let masks = SnowMask(outlines: placed).components().filter { $0.area >= 3 }
                if !masks.isEmpty { result.append(SnowWord(masks: masks, row: index)) }
                x += word.bounds.width + wordGap
            }
            top -= rowBounds[index].height + verticalGap
        }
        return result
    }

    private func joinedPaths(_ glyphs: [Glyph], size: CGFloat, introduction: Bool,
                             glyphOffset: Int) -> [SnowMask.Outline] {
        var joins: [SnowMask.Outline] = []
        var outlines: [SnowMask.Outline] = []
        var previous: Glyph?
        var shift: CGFloat = 0
        for original in glyphs {
            var glyph = original
            let owner = UInt8(clamping: glyphOffset + original.range.location + 1)
            glyph.path = translated(glyph.path, by: shift)
            if let previous, introduction || canJoin(previous, glyph) {
                let availableGap = glyph.path.boundingBoxOfPath.minX - previous.path.boundingBoxOfPath.maxX
                let adjustment = min(size * 0.043, max(0, availableGap - size * 0.014))
                shift -= adjustment
                glyph.path = translated(glyph.path, by: -adjustment)
                if let bridge = join(from: previous, to: glyph, size: size, introduction: introduction) {
                    // Paint the bridge first so a letter owns its overlapping edge.
                    joins.append(SnowMask.Outline(path: bridge, glyph: owner))
                }
            }
            outlines.append(SnowMask.Outline(path: glyph.path, glyph: owner))
            previous = glyph
        }
        return joins + outlines
    }

    private func canJoin(_ left: Glyph, _ right: Glyph) -> Bool {
        // Keep word boundaries, numerals, punctuation, and all-caps forms distinct.
        let lowercase = "abcdefghijklmnopqrstuvwxyz"
        let capitalsWithAnExit = "ACEHLMNRSUY"
        return NSMaxRange(left.range) == right.range.location && lowercase.contains(right.character) &&
            (lowercase.contains(left.character) || capitalsWithAnExit.contains(left.character))
    }

    private func translated(_ path: CGPath, by offset: CGFloat) -> CGPath {
        var transform = CGAffineTransform(translationX: offset, y: 0)
        return path.copy(using: &transform) ?? path
    }

    private struct PenTerminal {
        let height: CGFloat
        let slope: CGFloat
    }

    private func terminal(of character: Character, leaving: Bool) -> PenTerminal {
        if leaving {
            switch character {
            case "a", "d", "h", "i", "k", "m", "n", "u": return PenTerminal(height: 0.075, slope: 0.32)
            case "o", "v", "w": return PenTerminal(height: 0.235, slope: 0.08)
            case "r", "s": return PenTerminal(height: 0.115, slope: 0.26)
            case "c", "e": return PenTerminal(height: 0.10, slope: 0.60)
            case "l", "t": return PenTerminal(height: 0.092, slope: 0.49)
            default: return PenTerminal(height: 0.13, slope: 0.20)
            }
        }
        switch character {
        case "a", "c", "d", "e", "g", "o", "q": return PenTerminal(height: 0.17, slope: 0.83)
        case "b", "h", "k", "l": return PenTerminal(height: 0.23, slope: 0.92)
        case "f", "t": return PenTerminal(height: 0.16, slope: 0.55)
        case "m", "n", "p", "r": return PenTerminal(height: 0.13, slope: 0.78)
        default: return PenTerminal(height: 0.13, slope: 0.50)
        }
    }

    private func join(from left: Glyph, to right: Glyph, size: CGFloat, introduction: Bool) -> CGPath? {
        let pair = String([left.character, right.character])
        let penLifts = ["ll", "lt", "tt", "wf", "st", "ow"]
        guard introduction || (!penLifts.contains(pair) && !"fgjpqy".contains(left.character)) else { return nil }

        let exit = endpoints(of: left.path, fromRight: true, size: size)
        let entry = endpoints(of: right.path, fromRight: false, size: size)
        let out = terminal(of: left.character, leaving: true)
        let into = terminal(of: right.character, leaving: false)
        var best: (CGPoint, CGPoint, CGFloat)?
        for a in exit {
            for b in entry {
                let gap = b.x - a.x
                let rise = b.y - a.y
                guard gap > 1, gap <= size * (introduction ? 0.22 : 0.136),
                      abs(rise) <= size * (introduction ? 0.24 : 0.132) else { continue }
                let fromTerminal = abs(a.y - size * out.height) + abs(b.y - size * into.height)
                let distance = gap * 0.76 + abs(rise) * 0.55 + fromTerminal * 1.35
                if distance < (best?.2 ?? .infinity) { best = (a, b, distance) }
            }
        }
        guard let (start, end, _) = best else { return nil }
        let gap = end.x - start.x
        let control1 = start.offset(x: gap * 0.38, y: gap * 0.26 * out.slope)
        let control2 = end.offset(x: -gap * 0.30, y: -gap * 0.40 * into.slope)
        let radius = max(1.2, size * (introduction ? 0.016 : 0.0104))
        let samples = (0...12).map { index -> (CGPoint, CGFloat) in
            let t = CGFloat(index) / 12
            let u = 1 - t
            let a = u * u * u
            let b = 3 * u * u * t
            let c = 3 * u * t * t
            let d = t * t * t
            let x = a * start.x + b * control1.x + c * control2.x + d * end.x
            let y = a * start.y + b * control1.y + c * control2.y + d * end.y
            let taper = radius * (1 - 0.25 * sin(t * .pi))
            return (CGPoint(x: x, y: y), taper)
        }
        let bridge = CGMutablePath()
        bridge.addLines(between: samples.map { $0.0.offset(x: 0, y: $0.1) })
        for (point, height) in samples.reversed() {
            bridge.addLine(to: point.offset(x: 0, y: -height))
        }
        bridge.closeSubpath()
        return bridge
    }

    private func endpoints(of path: CGPath, fromRight: Bool, size: CGFloat) -> [CGPoint] {
        let bounds = path.boundingBoxOfPath
        let minY = max(bounds.minY + 1.5, size * 0.017)
        let maxY = min(bounds.maxY - 1, size * 0.29)
        guard minY < maxY else { return [] }
        let sign: CGFloat = fromRight ? -1 : 1
        let edge = fromRight ? bounds.maxX : bounds.minX
        return stride(from: minY, through: maxY, by: max(1, size * 0.017)).compactMap { y in
            stride(from: CGFloat(0.5), through: min(bounds.width, size * 0.29), by: 1.2).lazy
                .map { CGPoint(x: edge + $0 * sign, y: y) }
                .first(where: { point in
                    path.contains(point) && path.contains(point.offset(x: sign * max(1, size * 0.009), y: 0))
                })
                .map { $0.offset(x: sign * max(0.7, size * 0.005), y: 0) }
        }
    }

    private func paths(for line: CTLine, text: String) throws -> [Glyph] {
        let original = text as NSString
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        return try runs.flatMap { run -> [Glyph] in
            let count = CTRunGetGlyphCount(run)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let fontValue = attributes[kCTFontAttributeName] else { return [] }
            let font = fontValue as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            CTRunGetStringIndices(run, CFRange(), &indices)
            return try glyphs.indices.compactMap { index in
                let stringIndex = indices[index]
                guard stringIndex >= 0, stringIndex < original.length else { return nil }
                let range = original.rangeOfComposedCharacterSequence(at: stringIndex)
                let character = original.substring(with: range)
                let point = positions[index]
                var offset = CGAffineTransform(translationX: point.x, y: point.y)
                if glyphs[index] != 0, let first = character.first,
                   let path = CTFontCreatePathForGlyph(font, glyphs[index], &offset), !path.isEmpty {
                    return Glyph(path: path, character: first, range: range)
                }
                guard character.unicodeScalars.allSatisfy({
                    CharacterSet.whitespacesAndNewlines.contains($0) || $0.properties.generalCategory == .format
                }) else { throw SubmissionError.unsupported }
                return nil
            }
        }
    }
}
