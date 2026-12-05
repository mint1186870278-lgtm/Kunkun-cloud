import KunkunCore
import SwiftUI

struct ProductReport: View {
    let report: SleepReport
    let language: ProductLanguage
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                timeline
                if let heartRate = report.heartRate {
                    metric(heartRate, title: language.text("Heart rate", "心率"))
                }
                if let respiratoryRate = report.respiratoryRate {
                    metric(respiratoryRate, title: language.text("Respiratory rate", "呼吸频率"))
                }
            }
            .frame(maxWidth: 337).padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .clipped()
        .accessibilityIdentifier("morningReport")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ProductButton(title: language.text("See you tonight", "今晚见"), id: "closeReport", action: close)
                .frame(maxWidth: 337).padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 16)
                .frame(maxWidth: .infinity).background(ProductStyle.paper)
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image("morning").resizable().scaledToFit().frame(maxWidth: 230, maxHeight: 165)
                .accessibilityHidden(true)
            ProductHeading(title: language.text("Good morning", "早上好"), language: language)
                .padding(.top, 12)
            Text(language.text("Last night", "昨晚")).font(ProductStyle.font(language))
                .foregroundStyle(ProductStyle.secondary)
            if report.source == .mock {
                Text(language.text("Mock sleep data", "模拟睡眠数据"))
                    .font(ProductStyle.font(language, "body", 12, relativeTo: .caption))
                    .foregroundStyle(ProductStyle.secondary)
            }
        }.frame(maxWidth: .infinity)
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let seconds = report.totalSleepSeconds {
                Text(language.text("Time asleep", "睡眠时长")).font(ProductStyle.font(language))
                    .foregroundStyle(ProductStyle.secondary)
                Text(language.text("\(seconds / 3600)h \((seconds % 3600) / 60)m",
                                   "\(seconds / 3600)小时\((seconds % 3600) / 60)分"))
                    .font(ProductStyle.font(language, "medium", 38, relativeTo: .largeTitle))
            }
            if let segments = report.timeline, let start = segments.first?.start,
               let end = segments.last?.end, start < end {
                VStack(spacing: 4) {
                    timelineRow(language.text("Awake", "清醒"), state: .awake,
                                segments: segments, start: start, end: end)
                    timelineRow(language.text("Asleep", "睡眠"), state: .asleep,
                                segments: segments, start: start, end: end)
                    ticks(start, end).padding(.leading, 64)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(language.text("Sleep timeline", "睡眠时间轴") + ", " + clock(start) + " – " + clock(end))
            }
            if report.fellAsleepAt != nil || report.wokeUpAt != nil {
                HStack {
                    if let onset = report.fellAsleepAt { timestamp(language.text("Fell asleep", "入睡时间"), onset, .leading) }
                    Spacer()
                    if let wake = report.wokeUpAt { timestamp(language.text("Woke up", "醒来时间"), wake, .trailing) }
                }
            }
        }
    }

    private func timelineRow(_ label: String, state: SleepState, segments: [SleepSegment],
                             start: Date, end: Date) -> some View {
        HStack(spacing: 8) {
            Text(label).font(ProductStyle.font(language, "body", 11, relativeTo: .caption2))
                .foregroundStyle(ProductStyle.secondary).frame(width: 56, alignment: .leading)
            GeometryReader { area in
                let duration = end.timeIntervalSince(start)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: area.size.height / 2))
                    path.addLine(to: CGPoint(x: area.size.width, y: area.size.height / 2))
                }.stroke(ProductStyle.secondary, lineWidth: 1)
                ForEach(Array(segments.enumerated()), id: \.offset) { item in
                    if item.element.state == state {
                        let x = item.element.start.timeIntervalSince(start) / duration * area.size.width
                        let width = item.element.end.timeIntervalSince(item.element.start) / duration * area.size.width
                        RoundedRectangle(cornerRadius: 4).fill(ProductStyle.ink)
                            .frame(width: width, height: 20)
                            .position(x: x + width / 2, y: area.size.height / 2)
                    }
                }
            }.frame(height: 22)
        }
    }

    private func timestamp(_ label: String, _ date: Date, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label).font(ProductStyle.font(language)).foregroundStyle(ProductStyle.secondary)
            Text(clock(date)).font(ProductStyle.font(.english, "medium", 18))
        }
    }

    private func metric(_ metric: SleepMetric, title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(ProductStyle.ink).frame(height: 1)
            Text(title).font(ProductStyle.font(language, "medium", 18)).accessibilityAddTraits(.isHeader)
            if let average = metric.average {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(average.formatted(.number.precision(.fractionLength(0...1))))
                        .font(ProductStyle.font(.english, "medium", 38, relativeTo: .largeTitle))
                    Text(language.text(metric.unit + " · Average", "次/分 · 平均"))
                        .font(ProductStyle.font(language)).foregroundStyle(ProductStyle.secondary)
                }
            }
            if let samples = metric.samples, let first = samples.first, let last = samples.last {
                let start = report.fellAsleepAt ?? first.start
                let end = report.wokeUpAt ?? last.end ?? last.start
                chart(samples, start: start, end: end)
                    .accessibilityLabel(title)
                    .accessibilityValue(language.text("\(samples.count) recorded samples", "\(samples.count) 个采样"))
                if end > start { ticks(start, end) }
            }
        }
    }

    private func chart(_ samples: [MetricSample], start: Date, end: Date) -> some View {
        let values = samples.map(\.value)
        let minimum = values.min() ?? 0
        let maximum = values.max() ?? minimum
        return Canvas { canvas, size in
            let span = end.timeIntervalSince(start)
            let valueSpan = maximum - minimum
            for fraction in [0.0, 0.5, 1.0] {
                let y = 4 + (size.height - 8) * fraction
                let guide = Path { path in
                    path.move(to: .init(x: 0, y: y))
                    path.addLine(to: .init(x: size.width, y: y))
                }
                canvas.stroke(guide, with: .color(ProductStyle.line), lineWidth: 1)
            }
            var points: [CGPoint] = []
            for sample in samples {
                let fraction = span > 0 ? sample.start.timeIntervalSince(start) / span : 0.5
                let level = valueSpan > 0 ? (sample.value - minimum) / valueSpan : 0.5
                let x = 3 + (size.width - 6) * fraction
                let y = 4 + (size.height - 8) * (1 - level)
                if let end = sample.end, span > 0 {
                    let endX = 3 + (size.width - 6) * end.timeIntervalSince(start) / span
                    canvas.stroke(Path { path in
                        path.move(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: endX, y: y))
                    }, with: .color(ProductStyle.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                } else {
                    points.append(CGPoint(x: x, y: y))
                }
                canvas.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)),
                            with: .color(ProductStyle.ink))
            }
            if points.count == samples.count {
                canvas.stroke(Path { $0.addLines(points) }, with: .color(ProductStyle.ink), lineWidth: 1.5)
            }
        }.frame(height: 90)
    }

    private func ticks(_ start: Date, _ end: Date) -> some View {
        HStack {
            Text(clock(start))
            Spacer()
            Text(clock(start.addingTimeInterval(end.timeIntervalSince(start) / 2)))
            Spacer()
            Text(clock(end))
        }
        .font(ProductStyle.font(.english, "body", 11, relativeTo: .caption2))
        .foregroundStyle(ProductStyle.secondary)
    }

    private func clock(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_GB")
        format.timeZone = TimeZone(identifier: report.reportTimeZone)
        format.dateFormat = "HH:mm"
        return format.string(from: date)
    }
}
