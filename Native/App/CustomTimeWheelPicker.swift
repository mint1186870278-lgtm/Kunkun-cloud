import SwiftUI
import UIKit

struct CustomTimeWheelPicker: View {
    @Binding var time: Date
    let language: ProductLanguage

    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            column(.hour, count: 24, label: language.text("Hours", "小时"), id: "timeWheelHours",
                   alignment: .right)
            Text(":")
                .font(ProductStyle.fontName(.english, "medium").map { .custom($0, fixedSize: 38) }
                      ?? .system(size: 38, weight: .medium))
                .foregroundStyle(ProductStyle.ink)
                .accessibilityHidden(true)
            column(.minute, count: 60, label: language.text("Minutes", "分钟"), id: "timeWheelMinutes",
                   alignment: .left)
        }
        .frame(maxWidth: 337)
        .frame(height: 174)
    }

    private func column(_ component: Calendar.Component, count: Int, label: String, id: String,
                        alignment: NSTextAlignment) -> some View {
        TimeWheelColumn(value: calendar.component(component, from: time), count: count,
                        label: label, id: id, language: language.locale.identifier,
                        alignment: alignment, reduceMotion: reduceMotion) { value in
            var parts = calendar.dateComponents([.hour, .minute], from: time)
            parts.setValue(value, for: component)
            parts.second = 0
            // Strict matching preserves both fields even if today skips the chosen local time.
            let start = calendar.startOfDay(for: time).addingTimeInterval(-1)
            if let date = calendar.nextDate(after: start, matching: parts, matchingPolicy: .strict),
               date != time {
                time = date
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TimeWheelColumn: UIViewRepresentable {
    let value: Int
    let count: Int
    let label: String
    let id: String
    let language: String
    let alignment: NSTextAlignment
    let reduceMotion: Bool
    let onSelection: (Int) -> Void

    func makeUIView(context: Context) -> WheelScrollView {
        WheelScrollView(count: count, alignment: alignment)
    }

    func updateUIView(_ view: WheelScrollView, context: Context) {
        view.accessibilityLabel = label
        view.accessibilityIdentifier = id
        view.accessibilityLanguage = language
        view.reduceMotion = reduceMotion
        view.onSelection = onSelection
        view.sync(value)
    }
}

private final class WheelScrollView: UIScrollView, UIScrollViewDelegate {
    private struct Row {
        let regular = UILabel()
        let medium = UILabel()
    }

    private let rowHeight: CGFloat = 70
    private let middleCycle = 50
    private let count: Int
    private let rows = (0..<5).map { _ in Row() }
    private let regularFont = ProductStyle.fontName(.english, "body")
    private let mediumFont = ProductStyle.fontName(.english, "medium")
    private let feedback = UISelectionFeedbackGenerator()
    private var selection: Int?
    private var isPositioning = false
    var reduceMotion = false
    var onSelection: ((Int) -> Void)?

    init(count: Int, alignment: NSTextAlignment) {
        self.count = count
        super.init(frame: .zero)
        delegate = self
        decelerationRate = .fast
        showsVerticalScrollIndicator = false
        bounces = false
        scrollsToTop = false
        contentInsetAdjustmentBehavior = .never
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        for row in rows {
            for label in [row.regular, row.medium] {
                label.textAlignment = alignment
                label.isAccessibilityElement = false
                addSubview(label)
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: bounds.width, height: offset(for: lastIndex) + bounds.height)
        if contentSize != size { contentSize = size }
        renderRows()
    }

    func sync(_ value: Int) {
        // During a gesture the wheel is the source of selection; SwiftUI can coalesce updates.
        guard value != selection, !isTracking, !isDragging, !isDecelerating else { return }
        position(at: middleCycle * count + value)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        feedback.prepare()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isPositioning else { return }
        renderRows()
        let value = wrapped(nearestIndex(to: contentOffset.y))
        guard let previous = selection, value != previous else { return }
        selection = value
        feedback.selectionChanged()
        feedback.prepare()
        onSelection?(value)
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let destination = reduceMotion ? contentOffset.y : targetContentOffset.pointee.y
        targetContentOffset.pointee.y = offset(for: nearestIndex(to: destination))
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle()
    }

    override func accessibilityIncrement() { adjust(by: 1) }
    override func accessibilityDecrement() { adjust(by: -1) }

    private var lastIndex: Int { (2 * middleCycle + 1) * count - 1 }

    private func offset(for index: Int) -> CGFloat { CGFloat(index) * rowHeight }

    private func nearestIndex(to offset: CGFloat) -> Int {
        min(lastIndex, max(0, Int((offset / rowHeight).rounded())))
    }

    private func wrapped(_ index: Int) -> Int { (index % count + count) % count }

    private func settle() {
        let value = wrapped(nearestIndex(to: contentOffset.y))
        // Recenter to an identical run of rows only after the native scroll has stopped.
        position(at: middleCycle * count + value)
        onSelection?(value)
    }

    private func adjust(by delta: Int) {
        guard let selection else { return }
        let value = wrapped(selection + delta)
        position(at: middleCycle * count + value)
        feedback.selectionChanged()
        onSelection?(value)
    }

    private func position(at index: Int) {
        isPositioning = true
        let size = CGSize(width: bounds.width, height: offset(for: lastIndex) + bounds.height)
        if contentSize != size { contentSize = size }
        setContentOffset(CGPoint(x: 0, y: offset(for: index)), animated: false)
        selection = wrapped(index)
        accessibilityValue = String(format: "%02d", wrapped(index))
        renderRows()
        isPositioning = false
    }

    private func renderRows() {
        let selectedIndex = nearestIndex(to: contentOffset.y)
        for (slot, row) in rows.enumerated() {
            let index = selectedIndex + slot - 2
            let distance = abs(offset(for: index) - contentOffset.y) / rowHeight
            let proximity = max(0, 1 - distance)
            let emphasis = reduceMotion ? (index == selectedIndex ? CGFloat(1) : 0) : proximity
            let size = 24 + 14 * emphasis
            let color = UIColor(red: (117 - 89 * emphasis) / 255,
                                green: (120 - 89 * emphasis) / 255,
                                blue: (117 - 89 * emphasis) / 255, alpha: 1)
            let frame = CGRect(x: 0, y: offset(for: index) + (bounds.height - rowHeight) / 2,
                               width: bounds.width, height: rowHeight)
            let value = String(format: "%02d", wrapped(index))
            row.regular.frame = frame
            row.medium.frame = frame
            row.regular.text = value
            row.medium.text = value
            row.regular.font = regularFont.flatMap { UIFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
            row.medium.font = mediumFont.flatMap { UIFont(name: $0, size: size) } ?? .systemFont(ofSize: size, weight: .medium)
            row.regular.textColor = color
            row.medium.textColor = color
            row.regular.alpha = 1 - emphasis
            row.medium.alpha = emphasis
        }
    }
}
