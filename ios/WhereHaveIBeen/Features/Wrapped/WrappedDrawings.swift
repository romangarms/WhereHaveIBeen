import SwiftUI

struct WrappedDrawing: View {
    var visual: WrappedVisual
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 0.0

    var body: some View {
        drawing
            .onAppear {
                if reduceMotion {
                    progress = 1
                } else {
                    withAnimation(.easeInOut(duration: 1.4)) { progress = 1 }
                }
            }
    }

    @ViewBuilder
    private var drawing: some View {
        switch visual {
        case .map:
            EmptyView()
        case .calendar(let months):
            CalendarDrawing(months: months)
                .accessibilityElement()
                .accessibilityLabel("Every day of the year, shaded by distance")
        case .globe(let laps):
            GlobeDrawing(laps: laps, progress: progress)
                .accessibilityElement()
                .accessibilityLabel("\(WrappedText.number(laps * 100))% of the way around the Earth")
        case .clock(let byHour):
            ClockDrawing(byHour: byHour, progress: progress)
                .accessibilityElement()
                .accessibilityLabel("Distance by hour of day")
        case .moon(let fraction):
            MoonDrawing(fraction: fraction, progress: progress)
                .accessibilityElement()
                .accessibilityLabel("\(WrappedText.number(fraction * 100))% of the way to the Moon")
        }
    }
}

private struct CalendarDrawing: View {
    var months: [WrappedCalendar.Month]

    private static let cell = 12.0, pitch = 14.5, header = 16.0, gapX = 16.0, gapY = 12.0
    private static let monthWidth = 7 * pitch - 2.5
    private static let monthHeight = header + 6 * pitch - 2.5
    private static let size = CGSize(width: 3 * monthWidth + 2 * gapX, height: 4 * monthHeight + 3 * gapY)

    var body: some View {
        Canvas { context, size in
            let scale = size.width / Self.size.width
            context.scaleBy(x: scale, y: scale)
            for (index, month) in months.enumerated() {
                let x = Double(index % 3) * (Self.monthWidth + Self.gapX)
                let y = Double(index / 3) * (Self.monthHeight + Self.gapY)
                context.draw(
                    Text(month.name).font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.85)),
                    at: CGPoint(x: x, y: y), anchor: .topLeading)
                for (day, level) in month.days.enumerated() {
                    let slot = month.leading + day
                    let rect = CGRect(
                        x: x + Double(slot % 7) * Self.pitch, y: y + Self.header + Double(slot / 7) * Self.pitch,
                        width: Self.cell, height: Self.cell)
                    switch level {
                    case .outside:
                        context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 2.5), with: .color(.white.opacity(0.22)))
                    case .shade(let shade):
                        let opacity = [0.12, 0.32, 0.52, 0.74, 0.9, 1][min(max(shade, 0), 5)]
                        context.fill(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(.white.opacity(opacity)))
                    }
                }
            }
        }
        .aspectRatio(Self.size, contentMode: .fit)
        .frame(maxWidth: 340)
    }
}

private struct GlobeDrawing: View {
    var laps: Double
    var progress: Double

    private var rings: [Double] {
        (0..<4).compactMap { ring in
            let left = laps - Double(ring)
            return left > 0 ? min(1, left) : nil
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 240
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0.12)], center: .init(x: 0.35, y: 0.3), startRadius: 0, endRadius: 96 * unit))
                    .frame(width: 128 * unit, height: 128 * unit)
                ForEach([20.0, 50], id: \.self) { longitude in
                    Ellipse().stroke(.white.opacity(0.28))
                        .frame(width: 128 * unit * sin(longitude * .pi / 180), height: 128 * unit)
                }
                ForEach([-35.0, 0, 35], id: \.self) { latitude in
                    let width = 128 * unit * cos(latitude * .pi / 180)
                    Ellipse().stroke(.white.opacity(0.28))
                        .frame(width: width, height: width * 0.18)
                        .offset(y: 64 * unit * sin(latitude * .pi / 180))
                }
                ForEach(Array(rings.enumerated()), id: \.offset) { ring, fraction in
                    let radius = (80 + Double(ring) * 11) * unit
                    Circle().stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 5 * unit, dash: [2, 6]))
                        .frame(width: radius * 2, height: radius * 2)
                    Circle().trim(from: 0, to: fraction * progress)
                        .stroke(.white, style: StrokeStyle(lineWidth: 6 * unit, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: radius * 2, height: radius * 2)
                    if ring == rings.count - 1 {
                        Circle().fill(.white)
                            .frame(width: 14 * unit, height: 14 * unit)
                            .offset(y: -radius)
                            .rotationEffect(.degrees(360 * fraction * progress))
                    }
                }
                Text(laps >= 1 ? "\(WrappedText.number(laps, 1))×" : "\(WrappedText.number(laps * 100))%")
                    .font(.system(size: 28 * unit, weight: .heavy))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 290)
    }
}

private struct ClockDrawing: View {
    var byHour: [Double]
    var progress: Double

    var body: some View {
        let most = max(byHour.max() ?? 0, 1)
        let top = WrappedText.indexOfMax(byHour)
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 220
            ZStack {
                Circle().fill(.white.opacity(0.1)).frame(width: 68 * unit, height: 68 * unit)
                ForEach(Array(byHour.enumerated()), id: \.offset) { hour, km in
                    let width = (hour == top ? 9 : 7) * unit
                    let length = 58 * unit * max(0.04, km / most) * progress + width
                    Capsule().fill(.white.opacity(hour == top ? 1 : 0.55))
                        .frame(width: width, height: length)
                        .offset(y: -(38 * unit + length / 2))
                        .rotationEffect(.degrees((Double(hour) + 0.5) * 15))
                }
                ForEach([("12a", 0.0, -1.0), ("6a", 1, 0), ("12p", 0, 1), ("6p", -1, 0)], id: \.0) { label, x, y in
                    Text(label).font(.system(size: 10 * unit, weight: .bold)).opacity(0.85)
                        .offset(x: x * 23 * unit, y: y * 23 * unit)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 290)
    }
}

private struct MoonDrawing: View {
    var fraction: Double
    var progress: Double

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            body(named: "Earth", size: 48, opacity: 0.9)
            GeometryReader { proxy in
                let reach = proxy.size.width * min(1, fraction) * progress
                ZStack(alignment: .leading) {
                    Line().stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 7]))
                    Capsule().fill(.white).frame(width: reach, height: 5)
                    Circle().fill(.white).frame(width: 13, height: 13).offset(x: reach - 6.5)
                }
            }
            .frame(height: 48)
            body(named: "Moon", size: 32, opacity: 0.6)
        }
        .frame(maxWidth: 360)
    }

    private func body(named name: String, size: Double, opacity: Double) -> some View {
        VStack(spacing: 6) {
            Circle().fill(.white.opacity(opacity)).frame(width: size, height: size).frame(height: 48)
            Text(name).font(.caption.weight(.bold))
        }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}
