import MapKit
import SwiftUI

struct WrappedMap: UIViewRepresentable {
    var spec: WrappedMapSpec
    var color: UIColor

    func makeUIView(context: Context) -> WrappedMapView {
        WrappedMapView(spec: spec, color: color)
    }

    func updateUIView(_ view: WrappedMapView, context: Context) {}
}

/// Which part of the world a card's map frames.
enum WrappedMapFit {
    private static let homeRadiusM = 40_000.0
    private static let newRoadsSpanM = 500_000.0
    private static let closestZoom = 13.0

    static func rect(for spec: WrappedMapSpec) -> MKMapRect {
        if let area = spec.area {
            let regions = GeoJSONShapes.coverage(from: area).map(FitRegion.regions(for:)) ?? []
            if let heaviest = regions.max(by: { $0.weight < $1.weight }) {
                let latitude = MKMapPoint(x: heaviest.rect.midX, y: heaviest.rect.midY).coordinate.latitude
                let span = newRoadsSpanM * MKMapPointsPerMeterAtLatitude(latitude)
                return FitRegion.bestRect(regions, within: MKMapSize(width: span, height: span)) ?? heaviest.rect
            }
        }
        if !spec.heat.isEmpty, let home = spec.labels.first.flatMap(mapPoint) {
            let near = spec.heat.compactMap(mapPoint).filter { $0.distance(to: home) < homeRadiusM }
            return bounds(near + [home])
        }
        if spec.pins.count >= 20 {
            return bounds(mainBand(of: spec.pins.compactMap(mapPoint)))
        }
        let lines = (spec.lines + spec.jams).flatMap(projected)
        let markers = (spec.pins + spec.labels + spec.bubbles.map(\.position) + [spec.point].compactMap { $0 }).compactMap(mapPoint)
        return bounds(lines + markers)
    }

    /// The narrowest band of longitude holding 90% of the points, so one trip
    /// to Hawaii can't push everything else off a phone-shaped map.
    private static func mainBand(of points: [MKMapPoint]) -> [MKMapPoint] {
        let sorted = points.sorted { $0.x < $1.x }
        let count = Int((Double(sorted.count) * 0.9).rounded(.up))
        let start = (0...(sorted.count - count)).min { lhs, rhs in
            sorted[lhs + count - 1].x - sorted[lhs].x < sorted[rhs + count - 1].x - sorted[rhs].x
        } ?? 0
        return Array(sorted[start..<start + count])
    }

    /// Keeps a short trip from zooming in past street level, and a long one with
    /// a highlighted point from zooming out until the point says nothing.
    static func adjusted(_ rect: MKMapRect, spec: WrappedMapSpec, usable: CGSize) -> MKMapRect {
        let scale = max(rect.width / usable.width, rect.height / usable.height)
        if let minZoom = spec.minZoom, let point = spec.point.flatMap(mapPoint), scale > pointsPerPoint(minZoom) {
            return centred(on: point, scale: pointsPerPoint(minZoom), usable: usable)
        }
        if scale < pointsPerPoint(closestZoom) {
            return centred(on: MKMapPoint(x: rect.midX, y: rect.midY), scale: pointsPerPoint(closestZoom), usable: usable)
        }
        return rect
    }

    /// Map points per screen point at a web-map zoom level.
    private static func pointsPerPoint(_ zoom: Double) -> Double { pow(2, 20 - zoom) }

    private static func centred(on point: MKMapPoint, scale: Double, usable: CGSize) -> MKMapRect {
        let width = usable.width * scale, height = usable.height * scale
        return MKMapRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
    }

    static func mapPoint(_ position: [Double]) -> MKMapPoint? {
        guard position.count >= 2 else { return nil }
        return MKMapPoint(CLLocationCoordinate2D(latitude: position[1], longitude: position[0]))
    }

    /// A line in map units that keeps going past the antimeridian instead of
    /// doubling back across the whole world.
    static func projected(_ line: [[Double]]) -> [MKMapPoint] {
        let world = MKMapSize.world.width
        var points: [MKMapPoint] = []
        for position in line {
            guard var point = mapPoint(position) else { continue }
            if let last = points.last {
                point.x += ((last.x - point.x) / world).rounded() * world
            }
            points.append(point)
        }
        return points
    }

    private static func bounds(_ points: [MKMapPoint]) -> MKMapRect {
        points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }
    }
}

/// A still map with the card's track drawn over it in Core Animation layers.
/// The map never moves, so the layers stay aligned and can animate the line
/// being drawn, which overlay renderers can't do smoothly.
final class WrappedMapView: UIView, MKMapViewDelegate {
    private let spec: WrappedMapSpec
    private let color: UIColor
    private let map = MKMapView()
    private let canvas = UIView()
    private let fitRect: MKMapRect
    private var fittedSize = CGSize.zero
    private var projection = CGAffineTransform.identity
    private var hasAnimated = false

    init(spec: WrappedMapSpec, color: UIColor) {
        self.spec = spec
        self.color = color
        fitRect = WrappedMapFit.rect(for: spec)
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .light
        clipsToBounds = true
        map.delegate = self
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        map.isUserInteractionEnabled = false
        map.showsCompass = false
        addSubview(map)
        addSubview(canvas)
        if !spec.heat.isEmpty {
            let cells = spec.heat.filter { $0.count >= 3 }.map { [Int(($0[0] * 100).rounded()), Int(($0[1] * 100).rounded()), Int($0[2])] }
            map.addOverlay(HeatmapOverlay(grid: HeatGrid(cells: cells, cellDeg: 0.01)), level: .aboveRoads)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        map.frame = bounds
        canvas.frame = bounds
        let padding = UIEdgeInsets(top: 72, left: 32, bottom: 32, right: 32)
        let usable = bounds.inset(by: padding).size
        guard window != nil, bounds.size != fittedSize, usable.width > 0, usable.height > 0 else { return }
        fittedSize = bounds.size
        if !fitRect.isNull {
            map.setVisibleMapRect(WrappedMapFit.adjusted(fitRect, spec: spec, usable: usable), edgePadding: padding, animated: false)
        }
        draw()
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        if fittedSize != .zero { draw() }
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        (overlay as? HeatmapOverlay).map(HeatmapRenderer.init(overlay:)) ?? MKOverlayRenderer(overlay: overlay)
    }

    private func screen(_ point: MKMapPoint) -> CGPoint {
        CGPoint(x: point.x, y: point.y).applying(projection)
    }

    private func screen(_ position: [Double]) -> CGPoint? {
        WrappedMapFit.mapPoint(position).map(screen)
    }

    /// Map units to view points. `visibleMapRect` can't give this: it leaves out
    /// the safe area the map extends under.
    private func currentProjection() -> CGAffineTransform? {
        let rect = map.visibleMapRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let a = MKMapPoint(x: rect.minX + rect.width / 4, y: rect.minY + rect.height / 4)
        let b = MKMapPoint(x: rect.midX, y: rect.midY)
        let screenA = map.convert(a.coordinate, toPointTo: self)
        let screenB = map.convert(b.coordinate, toPointTo: self)
        let scaleX = (screenB.x - screenA.x) / (b.x - a.x)
        let scaleY = (screenB.y - screenA.y) / (b.y - a.y)
        guard scaleX.isFinite, scaleY.isFinite, scaleX > 0, scaleY > 0 else { return nil }
        return CGAffineTransform(a: scaleX, b: 0, c: 0, d: scaleY, tx: screenA.x - a.x * scaleX, ty: screenA.y - a.y * scaleY)
    }

    private func draw() {
        guard let current = currentProjection(), current != projection else { return }
        projection = current
        canvas.subviews.forEach { $0.removeFromSuperview() }
        canvas.layer.sublayers = nil

        if let area = spec.area { drawArea(area) }
        drawLines()
        for jam in spec.jams {
            addLine(path(jam), color: UIColor(red: 0.88, green: 0.09, blue: 0.18, alpha: 0.95), width: 9)
        }
        if spec.showsEnds, let start = spec.lines.first?.first.flatMap(screen),
           let end = spec.lines.last.map(WrappedMapFit.projected)?.last.map(screen) {
            addDot(start, radius: 6, fill: color, stroke: .white)
            addDot(end, radius: 7, fill: .white, stroke: color)
        }
        spec.pins.compactMap(screen).forEach { addDot($0, radius: 5, fill: color, stroke: .white, width: 2) }
        for bubble in spec.bubbles {
            guard let centre = screen(bubble.position) else { continue }
            addDot(centre, radius: 10 + 18 * bubble.size, fill: color.withAlphaComponent(0.7), stroke: .white, width: 2)
        }
        if let point = spec.point.flatMap(screen) { addDot(point, radius: 10, fill: color, stroke: .white) }
        for (index, position) in spec.labels.enumerated().reversed() {
            if let centre = screen(position) { addNumber(index + 1, at: centre) }
        }
        hasAnimated = true
    }

    private func drawLines() {
        let animates = !hasAnimated && !UIAccessibility.isReduceMotionEnabled
        for (index, line) in spec.lines.enumerated() where line.count >= 2 {
            let path = path(line)
            switch spec.lineStyle {
            case .flight:
                addLine(path, color: color, width: 3).lineDashPattern = [2, 8]
            case .overlapping:
                let layer = addLine(path, color: color.withAlphaComponent(0.35), width: 3)
                if animates { drawOn(layer, delay: 0.15 + min(Double(index) * 0.04, 2), duration: 0.9) }
            case .track, .road:
                let width: CGFloat = spec.lineStyle == .road ? 7 : 4
                addLine(path, color: .white.withAlphaComponent(0.9), width: width + 4)
                let layer = addLine(path, color: color, width: width)
                if animates { drawOn(layer, delay: 0.15, duration: 1.6) }
            }
        }
    }

    private func drawArea(_ area: GeoJSONGeometry) {
        let polygons: [[[[Double]]]] = switch area {
        case .polygon(let rings): [rings]
        case .multiPolygon(let polygons): polygons
        default: []
        }
        let path = CGMutablePath()
        for ring in polygons.joined() where ring.count >= 3 {
            path.addLines(between: WrappedMapFit.projected(ring).map(screen))
            path.closeSubpath()
        }
        let layer = addLine(path, color: color.withAlphaComponent(0.9), width: 2.5)
        layer.fillColor = color.withAlphaComponent(0.55).cgColor
        layer.fillRule = .evenOdd
    }

    private func path(_ line: [[Double]]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: WrappedMapFit.projected(line).map(screen))
        return path
    }

    @discardableResult
    private func addLine(_ path: CGPath, color: UIColor, width: CGFloat) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.path = path
        layer.strokeColor = color.cgColor
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        canvas.layer.addSublayer(layer)
        return layer
    }

    private func addDot(_ centre: CGPoint, radius: CGFloat, fill: UIColor, stroke: UIColor, width: CGFloat = 3) {
        let rect = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
        addLine(CGPath(ellipseIn: rect, transform: nil), color: stroke, width: width).fillColor = fill.cgColor
    }

    private func addNumber(_ number: Int, at centre: CGPoint) {
        let label = UILabel(frame: CGRect(x: centre.x - 12, y: centre.y - 12, width: 24, height: 24))
        label.text = String(number)
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 13, weight: .heavy)
        label.textColor = UIColor(red: 0.17, green: 0.24, blue: 0.31, alpha: 1)
        label.layer.backgroundColor = UIColor.white.cgColor
        label.layer.cornerRadius = 12
        label.layer.borderWidth = 1
        label.layer.borderColor = UIColor.black.withAlphaComponent(0.15).cgColor
        canvas.addSubview(label)
    }

    private func drawOn(_ layer: CAShapeLayer, delay: Double, duration: Double) {
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.fromValue = 0
        animation.toValue = 1
        animation.beginTime = CACurrentMediaTime() + delay
        animation.duration = duration
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "draw")
    }
}
