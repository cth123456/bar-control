import AppKit

/// A two-thumb interval control for the custom charge band. Values are whole
/// percentages and the endpoints may never cross.
@MainActor
final class ChargingRangeSlider: NSControl {
    enum Endpoint { case lower, upper }

    var lowerValue: Int { didSet { normalize(changed: .lower) } }
    var upperValue: Int { didSet { normalize(changed: .upper) } }
    var valueRange = 50...100 { didSet { normalize(changed: activeEndpoint) } }
    private(set) var activeEndpoint: Endpoint = .lower

    init(lower: Int, upper: Int, target: AnyObject?, action: Selector?) {
        lowerValue = lower
        upperValue = upper
        super.init(frame: .zero)
        self.target = target
        self.action = action
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("自定义涓流充电区间")
        updateAccessibilityValue()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func setValues(lower: Int, upper: Int, changed: Endpoint = .lower, sendAction: Bool = false) {
        let normalized = Self.normalized(lower: lower, upper: upper, range: valueRange, changed: changed)
        lowerValue = normalized.lower
        upperValue = normalized.upper
        updateAccessibilityValue()
        needsDisplay = true
        if sendAction { _ = self.sendAction(action, to: target) }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let track = trackRect
        let centerY = track.midY
        let minimumLabel = "\(valueRange.lowerBound)%" as NSString
        let maximumLabel = "\(valueRange.upperBound)%" as NSString
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        minimumLabel.draw(at: NSPoint(x: 0, y: 0), withAttributes: labelAttributes)
        let maximumWidth = maximumLabel.size(withAttributes: labelAttributes).width
        maximumLabel.draw(at: NSPoint(x: bounds.width - maximumWidth, y: 0), withAttributes: labelAttributes)

        let line = NSRect(x: track.minX, y: centerY - 2, width: track.width, height: 4)
        NSColor.tertiaryLabelColor.withAlphaComponent(0.28).setFill()
        NSBezierPath(roundedRect: line, xRadius: 2, yRadius: 2).fill()

        let lowX = xPosition(for: lowerValue)
        let highX = xPosition(for: upperValue)
        let selected = NSRect(x: lowX, y: centerY - 2, width: max(1, highX - lowX), height: 4)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: selected, xRadius: 2, yRadius: 2).fill()

        drawThumb(at: lowX, selected: activeEndpoint == .lower)
        drawThumb(at: highX, selected: activeEndpoint == .upper)
    }

    override func mouseDown(with event: NSEvent) { updateFrom(event) }
    override func mouseDragged(with event: NSEvent) { updateFrom(event) }

    override func keyDown(with event: NSEvent) {
        let delta: Int
        switch event.keyCode {
        case 123, 125: delta = -1 // left / down
        case 124, 126: delta = 1 // right / up
        default: super.keyDown(with: event); return
        }
        if activeEndpoint == .lower {
            setValues(lower: lowerValue + delta, upper: upperValue, changed: .lower)
        } else {
            setValues(lower: lowerValue, upper: upperValue + delta, changed: .upper)
        }
        updateAccessibilityValue()
        _ = sendAction(action, to: target)
    }

    private var trackRect: NSRect {
        NSRect(x: 9, y: 10, width: max(1, bounds.width - 18), height: max(14, bounds.height - 12))
    }

    private func xPosition(for value: Int) -> CGFloat {
        let range = valueRange
        let fraction = CGFloat(value - range.lowerBound) / CGFloat(max(1, range.upperBound - range.lowerBound))
        return trackRect.minX + fraction * trackRect.width
    }

    private func drawThumb(at x: CGFloat, selected: Bool) {
        let size: CGFloat = selected ? 16 : 14
        let rect = NSRect(x: x - size / 2, y: trackRect.midY - size / 2, width: size, height: size)
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor.controlAccentColor.withAlphaComponent(selected ? 0.85 : 0.55).setStroke()
        let outline = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        outline.lineWidth = selected ? 2 : 1.5
        outline.stroke()
    }

    private func updateFrom(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let x = min(trackRect.maxX, max(trackRect.minX, point.x))
        let fraction = (x - trackRect.minX) / trackRect.width
        let raw = valueRange.lowerBound + Int((fraction
            * CGFloat(valueRange.upperBound - valueRange.lowerBound)).rounded())
        let lowerDistance = abs(xPosition(for: lowerValue) - x)
        let upperDistance = abs(xPosition(for: upperValue) - x)
        if event.type == .leftMouseDown {
            activeEndpoint = lowerDistance <= upperDistance ? .lower : .upper
        }
        if activeEndpoint == .lower {
            setValues(lower: raw, upper: upperValue, changed: .lower)
        } else {
            setValues(lower: lowerValue, upper: raw, changed: .upper)
        }
        updateAccessibilityValue()
        _ = sendAction(action, to: target)
    }

    private func normalize(changed endpoint: Endpoint) {
        let pair = Self.normalized(lower: lowerValue, upper: upperValue, range: valueRange, changed: endpoint)
        if pair.lower != lowerValue { lowerValue = pair.lower }
        if pair.upper != upperValue { upperValue = pair.upper }
    }

    private func updateAccessibilityValue() {
        setAccessibilityValue("\(lowerValue)–\(upperValue)%")
        setAccessibilityHelp("左右键调整当前选中的\(activeEndpoint == .lower ? "下限" : "上限")；点击端点后可切换。")
    }

    static func normalized(
        lower: Int,
        upper: Int,
        range: ClosedRange<Int>,
        changed: Endpoint = .lower
    ) -> (lower: Int, upper: Int) {
        let gap = 1
        guard range.count > gap else { return (range.lowerBound, range.upperBound) }
        var low = min(range.upperBound - gap, max(range.lowerBound, lower))
        var high = min(range.upperBound, max(range.lowerBound + gap, upper))
        if low >= high {
            if changed == .lower { low = high - gap } else { high = low + gap }
        }
        return (low, high)
    }
}
