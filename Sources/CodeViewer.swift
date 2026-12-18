import AppKit

/// 行番号（見えている行だけ描く）
final class LineNumberRuler: NSRulerView {
    private weak var textView: NSTextView?
    private var lineStarts: [Int] = [0]
    private var textLength = 0
    private let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor.tertiaryLabelColor,
    ]

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 40
        clipsToBounds = true
    }

    required init(coder: NSCoder) { fatalError() }

    func update(_ units: [UInt16]) {
        var starts = [0]
        starts.reserveCapacity(units.count / 30)
        for (i, c) in units.enumerated() where c == 10 { starts.append(i + 1) }
        lineStarts = starts
        textLength = units.count
        let digits = max(3, String(starts.count).count)
        ruleThickness = CGFloat(digits) * 7 + 20
        needsDisplay = true
    }

    private func lineIndex(for char: Int) -> Int {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= char { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let glyphs = lm.glyphRange(forBoundingRect: tv.visibleRect, in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let offsetY = convert(NSPoint.zero, from: tv).y + tv.textContainerOrigin.y
        var line = lineIndex(for: chars.location)
        while line < lineStarts.count {
            let ci = lineStarts[line]
            if ci > NSMaxRange(chars) { break }
            var r: NSRect
            if ci >= textLength {
                r = lm.extraLineFragmentRect
                if r.height == 0 { break }
            } else {
                r = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: ci), effectiveRange: nil)
            }
            let label = "\(line + 1)" as NSString
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: ruleThickness - 10 - size.width, y: r.minY + offsetY + (r.height - size.height) / 2), withAttributes: attrs)
            line += 1
        }
    }
}

/// コード・テキストの表示（編集はしない）。等幅・行番号・色分け・⌘F の検索
final class CodeViewer: NSView {
    let scroll = NSScrollView()
    let textView: NSTextView
    private let ruler: LineNumberRuler
    private var gen = 0
    private var currentText = ""
    private var currentSpec: LangSpec?
    private var fontSize: CGFloat = {
        let v = defaults.double(forKey: "codeFontSize")
        return v > 0 ? CGFloat(v) : 12.5
    }()

    var wrap = false {
        didSet { if wrap != oldValue { applyWrap() } }
    }

    init() {
        let storage = NSTextStorage()
        let lm = NSLayoutManager()
        lm.allowsNonContiguousLayout = true
        storage.addLayoutManager(lm)
        let tc = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        lm.addTextContainer(tc)
        textView = NSTextView(frame: .zero, textContainer: tc)
        ruler = LineNumberRuler(textView: textView, scrollView: scroll)
        super.init(frame: .zero)

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 6, height: 10)
        textView.isVerticallyResizable = true
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.backgroundColor = .textBackgroundColor
        textView.drawsBackground = true

        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        fill(scroll)

        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(redrawRuler), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(redrawRuler), name: NSView.frameDidChangeNotification, object: textView)
        applyWrap()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func redrawRuler() { ruler.needsDisplay = true }

    private var font: NSFont { .monospacedSystemFont(ofSize: fontSize, weight: .regular) }

    func show(text: String, spec: LangSpec?, keepScroll: Bool) {
        currentText = text
        currentSpec = spec
        let origin = scroll.contentView.bounds.origin
        gen += 1
        let g = gen
        let f = font
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 2
        let charW = ("0" as NSString).size(withAttributes: [.font: f]).width
        para.defaultTabInterval = charW * 4
        para.tabStops = []
        let attr = NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: NSColor.textColor, .paragraphStyle: para])
        textView.textStorage?.setAttributedString(attr)
        let units = Array(text.utf16)
        ruler.update(units)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        if keepScroll, let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(forBoundingRect: NSRect(origin: origin, size: scroll.contentSize), in: tc)
            textView.scroll(origin)
        } else {
            textView.scroll(.zero)
        }
        ruler.needsDisplay = true

        guard let spec, units.count < 1_500_000 else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let toks = Highlighter.tokens(units, spec)
            DispatchQueue.main.async {
                guard g == self.gen, let ts = self.textView.textStorage, ts.length == units.count else { return }
                ts.beginEditing()
                for (r, k) in toks where NSMaxRange(r) <= ts.length {
                    ts.addAttribute(.foregroundColor, value: Highlighter.color(k), range: r)
                }
                ts.endEditing()
            }
        }
    }

    func zoom(_ step: Int) {
        fontSize = step == 0 ? 12.5 : min(28, max(9, fontSize + CGFloat(step)))
        defaults.set(Double(fontSize), forKey: "codeFontSize")
        show(text: currentText, spec: currentSpec, keepScroll: true)
    }

    func showFind() {
        window?.makeFirstResponder(textView)
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        textView.performTextFinderAction(item)
    }

    private func applyWrap() {
        guard let tc = textView.textContainer else { return }
        if wrap {
            scroll.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            tc.widthTracksTextView = true
            textView.frame.size.width = scroll.contentSize.width
        } else {
            scroll.hasHorizontalScroller = true
            textView.isHorizontallyResizable = true
            tc.widthTracksTextView = false
            tc.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
        textView.layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: 0, length: textView.string.utf16.count), actualCharacterRange: nil)
        ruler.needsDisplay = true
    }
}
