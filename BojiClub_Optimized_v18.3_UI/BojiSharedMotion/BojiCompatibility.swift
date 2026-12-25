import SwiftUI

// 两端仅在旧系统使用单参数重载。旧重载调用的是变化前安装的闭包，捕获对应旧值。
extension View {
    @ViewBuilder
    func bojiOnChange<Value: Equatable>(of value: Value, initial: Bool = false,
                                        _ action: @escaping (Value, Value) -> Void) -> some View {
        if #available(iOS 17, watchOS 10, *) {
            onChange(of: value, initial: initial, action)
        } else {
            onChange(of: value, perform: { [value] next in action(value, next) })
                .onAppear { if initial { action(value, value) } }
        }
    }
}

#if os(iOS)
import Charts
import UIKit
import AVFoundation

extension View {
    @ViewBuilder
    func bojiDestination<Item: Hashable, Destination: View>(
        item: Binding<Item?>, @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        if #available(iOS 17, *) {
            navigationDestination(item: item, destination: destination)
        } else {
            navigationDestination(isPresented: Binding(
                get: { item.wrappedValue != nil },
                set: { if !$0 { item.wrappedValue = nil } }
            )) {
                if let route = item.wrappedValue { destination(route) }
            }
        }
    }

    @ViewBuilder func bojiCircleBorder() -> some View {
        if #available(iOS 17, *) { buttonBorderShape(.circle) }
        else { buttonBorderShape(.capsule) }
    }

    @ViewBuilder func bojiMargins(_ edges: Edge.Set, _ amount: CGFloat) -> some View {
        if #available(iOS 17, *) { contentMargins(edges, amount, for: .scrollContent) }
        else { padding(edges, amount) }
    }

    @ViewBuilder func bojiSectionSpacing(_ spacing: CGFloat) -> some View {
        if #available(iOS 17, *) { listSectionSpacing(spacing) }
        else { self }
    }

    @ViewBuilder func bojiRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center,
                                         _ length: @escaping (CGFloat, Axis) -> CGFloat = { value, _ in value }) -> some View {
        if #available(iOS 17, *) {
            containerRelativeFrame(axes, alignment: alignment, length)
        } else if axes.contains(.horizontal) {
            frame(width: max(1, length(UIScreen.main.bounds.width, .horizontal)), alignment: alignment)
        } else {
            frame(height: max(1, length(UIScreen.main.bounds.height, .vertical)), alignment: alignment)
        }
    }

    @ViewBuilder func bojiChartSelection(value: Binding<Date?>) -> some View {
        if #available(iOS 17, *) {
            chartXSelection(value: value)
        } else {
            chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            let plot = geometry[proxy.plotAreaFrame]
                            let x = min(max(0, drag.location.x - plot.minX), plot.width)
                            value.wrappedValue = proxy.value(atX: x, as: Date.self)
                        }.onEnded { _ in value.wrappedValue = nil })
                }
            }
        }
    }

    @ViewBuilder func bojiFeedback<T: Equatable>(_ kind: BojiFeedback16, trigger: T) -> some View {
        if #available(iOS 17, *) {
            sensoryFeedback(kind.system, trigger: trigger)
        } else {
            onChange(of: trigger, perform: { _ in Task { @MainActor in kind.play() } })
        }
    }
}

enum BojiFeedback16 {
    case success, selection, medium, heavy

    @available(iOS 17, *)
    var system: SensoryFeedback {
        switch self {
        case .success: return .success
        case .selection: return .selection
        case .medium: return .impact(weight: .medium)
        case .heavy: return .impact(weight: .heavy)
        }
    }

    @MainActor func play() {
        switch self {
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .heavy: UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
    }
}

extension ContentTransition {
    static func bojiNumeric(value: Double) -> ContentTransition {
        if #available(iOS 17, *) { return .numericText(value: value) }
        return .numericText()
    }
    static var bojiReplace: ContentTransition {
        if #available(iOS 17, *) { return .symbolEffect(.replace) }
        return .opacity
    }
}

extension ChartProxy {
    var bojiPlotFrame: Anchor<CGRect>? {
        if #available(iOS 17, *) { return plotFrame }
        return plotAreaFrame
    }
}

struct BojiEmptyState: View {
    let title: String
    let symbol: String
    let detail: Text
    init(_ title: String, systemImage: String, description: Text) {
        self.title = title
        symbol = systemImage
        detail = description
    }
    var body: some View {
        if #available(iOS 17, *) {
            ContentUnavailableView(title, systemImage: symbol, description: detail)
        } else {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary)
                Text(title).font(.title3.bold())
                detail.font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity).padding()
        }
    }
}

struct BojiLegacyRing: View {
    let slices: [(String, Double, Color)]
    let ratio: CGFloat
    var selection: Binding<Double?>? = nil

    var body: some View {
        let values = slices.map { max(0, $0.1) }
        let total = max(values.reduce(0, +), 0.00001)
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let stroke = size * (1 - ratio) / 2
            ZStack {
                ForEach(slices.indices, id: \.self) { index in
                    let start = values.prefix(index).reduce(0, +)
                    let end = start + values[index]
                    let gap = min(0.005, (end - start) / total / 4)
                    Circle()
                        .trim(from: CGFloat(start / total + gap), to: CGFloat(end / total - gap))
                        .stroke(slices[index].2, lineWidth: stroke)
                        .rotationEffect(.degrees(-90))
                        .padding(stroke / 2)
                        .accessibilityLabel(slices[index].0)
                        .accessibilityValue("\(Int(100 * values[index] / total))%")
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .onTapGesture { point in
                let x = point.x - size / 2
                let y = point.y - size / 2
                if hypot(x, y) < size * ratio / 2 { selection?.wrappedValue = nil; return }
                let angle = atan2(Double(x), -Double(y))
                selection?.wrappedValue = (angle < 0 ? angle + 2 * .pi : angle) / (2 * .pi) * total
            }
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

/// `Gesture.onChanged` 要求手势值 Equatable（CGFloat / CGPoint 都是，自动合成）。
struct BojiPinchValue: Equatable {
    let magnification: CGFloat
    let startLocation: CGPoint
}

extension Path {
    /// 挖洞（布尔减）。SwiftUI 的 `Path.subtracting` 要 iOS 17；CoreGraphics 的 `CGPath.subtracting` iOS 16 就有，结果一样。
    func bojiSubtracting(_ other: Path) -> Path {
        Path(cgPath.subtracting(other.cgPath))
    }
}

func bojiPinch(center: CGPoint = .zero) -> AnyGesture<BojiPinchValue> {
    if #available(iOS 17, *) {
        return AnyGesture(MagnifyGesture().map {
            BojiPinchValue(magnification: $0.magnification, startLocation: $0.startLocation)
        })
    }
    return AnyGesture(MagnificationGesture().map {
        BojiPinchValue(magnification: $0, startLocation: center)
    })
}

enum BojiMicrophone {
    static func request(_ reply: @escaping (Bool) -> Void) {
        if #available(iOS 17, *) { AVAudioApplication.requestRecordPermission(completionHandler: reply) }
        else { AVAudioSession.sharedInstance().requestRecordPermission(reply) }
    }
}
#endif

#if os(iOS)
extension View {
    @ViewBuilder func bojiBounce<T: Equatable>(_ value: T, layered: Bool = false) -> some View {
        if #available(iOS 17, *) {
            if layered { symbolEffect(.bounce.up.byLayer, value: value) }
            else { symbolEffect(.bounce, value: value) }
        } else { self }
    }
    @ViewBuilder func bojiPulse() -> some View {
        if #available(iOS 17, *) { symbolEffect(.pulse, options: .repeating) }
        else { self }
    }
    @ViewBuilder func bojiVariableColor(_ active: Bool, repeats: Bool = false) -> some View {
        if #available(iOS 17, *) {
            if repeats { symbolEffect(.variableColor.iterative, options: .repeating, isActive: active) }
            else { symbolEffect(.variableColor.iterative, isActive: active) }
        } else { self }
    }
    @ViewBuilder func bojiSheetRadius(_ radius: CGFloat) -> some View {
        if #available(iOS 16.4, *) { presentationCornerRadius(radius) }
        else { self }
    }
    @ViewBuilder func bojiSheetBackground<S: ShapeStyle>(_ style: S) -> some View {
        if #available(iOS 16.4, *) { presentationBackground(style) }
        else { background(style) }
    }
    @ViewBuilder func bojiSheetInteraction(scrolls: Bool) -> some View {
        if #available(iOS 16.4, *) { presentationContentInteraction(scrolls ? .scrolls : .resizes) }
        else { self }
    }
    @ViewBuilder func bojiAdaptation(popover: Bool) -> some View {
        if #available(iOS 16.4, *) { presentationCompactAdaptation(popover ? .popover : .sheet) }
        else { self }
    }
    @ViewBuilder func bojiScrollBounce() -> some View {
        if #available(iOS 16.4, *) { scrollBounceBehavior(.basedOnSize) }
        else { self }
    }
    @ViewBuilder func bojiScrollTargets() -> some View {
        if #available(iOS 17, *) { scrollTargetLayout() }
        else { self }
    }
    @ViewBuilder func bojiAligned() -> some View {
        if #available(iOS 17, *) { scrollTargetBehavior(.viewAligned) }
        else { self }
    }
    @ViewBuilder func bojiUnclip() -> some View {
        if #available(iOS 17, *) { scrollClipDisabled() }
        else { self }
    }
    @ViewBuilder func bojiHeroTransition() -> some View {
        if #available(iOS 17, *) {
            scrollTransition(.interactive, axis: .vertical) { content, phase in
                content
                    .scaleEffect(phase.value < 0 ? 1 + phase.value * 0.06 : 1, anchor: .bottom)
                    .brightness(phase.value < 0 ? phase.value * 0.12 : 0)
            }
        } else { self }
    }
}

// iOS 16 横向卡片利用锚点测量可见卡片，保留选择和页码同步。
private struct BojiCardBounds<ID: Hashable>: PreferenceKey {
    static var defaultValue: [ID: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [ID: Anchor<CGRect>], nextValue: () -> [ID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func bojiCardID<ID: Hashable>(_ id: ID) -> some View {
        self.id(id).anchorPreference(key: BojiCardBounds<ID>.self, value: .bounds) { [id: $0] }
    }
}

struct BojiCardStrip16<ID: Hashable, Items: View>: View {
    @Binding var selected: ID?
    let spacing: CGFloat
    let inset: CGFloat
    let initialID: ID?
    private let items: () -> Items
    @State private var lastMeasured: ID?

    init(selected: Binding<ID?>, spacing: CGFloat, inset: CGFloat, initialID: ID? = nil,
         @ViewBuilder items: @escaping () -> Items) {
        self._selected = selected
        self.spacing = spacing
        self.inset = inset
        self.initialID = initialID
        self.items = items
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: spacing) { items() }.padding(.horizontal, inset)
            }
            .onAppear {
                if let first = initialID ?? selected {
                    lastMeasured = first
                    proxy.scrollTo(first, anchor: .center)
                }
            }
            .onChange(of: selected, perform: { target in
                guard let target, target != lastMeasured else { return }
                lastMeasured = target
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(target, anchor: .center)
                }
            })
            .overlayPreferenceValue(BojiCardBounds<ID>.self) { anchors in
                GeometryReader { geo in
                    let center = geo.size.width / 2
                    let closest = anchors.min { lhs, rhs in
                        abs(geo[lhs.value].midX - center) < abs(geo[rhs.value].midX - center)
                    }?.key
                    Color.clear
                        .onChange(of: closest, perform: { id in
                            if let id, id != selected {
                                lastMeasured = id
                                selected = id
                            }
                        })
                }.allowsHitTesting(false)
            }
        }
    }
}
#endif

#if os(iOS)
import MapKit

/// 旧版 MapKit 只负责显示。路线和训练统计仍由原来的跑步引擎管理。
struct BojiRouteMap16: UIViewRepresentable {
    var points: [CLLocationCoordinate2D] = []
    var live = true
    var center: CLLocationCoordinate2D? = nil
    var tint: Color = BojiColor.emerald
    var markers = false

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastCenter: CLLocationCoordinate2D?
        var route: MKPolyline?
        var pins: [MKPointAnnotation] = []
        var coordinates: [CLLocationCoordinate2D] = []
        var color = UIColor.systemGreen
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.lineWidth = 5
            renderer.strokeColor = color
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? MKPointAnnotation else { return nil }
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "route") as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: "route")
            view.annotation = pin
            view.markerTintColor = pin.title == "起点" ? .systemGreen : .systemOrange
            view.glyphText = pin.title == "起点" ? "起" : "终"
            return view
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.showsUserLocation = live
        if let center {
            map.setRegion(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)), animated: false)
        } else if live {
            map.setUserTrackingMode(.follow, animated: false)
        }
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let cache = context.coordinator
        if let center, CLLocationCoordinate2DIsValid(center),
           cache.lastCenter?.latitude != center.latitude || cache.lastCenter?.longitude != center.longitude {
            cache.lastCenter = center
            map.setCenter(center, animated: false)
        }
        let valid = points.filter { CLLocationCoordinate2DIsValid($0) }
        guard !cache.coordinates.elementsEqual(valid, by: {
            $0.latitude == $1.latitude && $0.longitude == $1.longitude
        }) else { return }
        cache.coordinates = valid
        if let previous = cache.route { map.removeOverlay(previous); cache.route = nil }
        if !cache.pins.isEmpty { map.removeAnnotations(cache.pins); cache.pins = [] }
        guard let start = valid.first, let finish = valid.last else { return }
        if valid.count == 1 && !live {
            map.setRegion(MKCoordinateRegion(center: start, span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)), animated: false)
        }
        if valid.count > 1 {
            let line = MKPolyline(coordinates: valid, count: valid.count)
            cache.route = line
            cache.color = UIColor(tint)
            map.addOverlay(line)
            if !live {
                let rect = line.boundingMapRect
                if rect.width > 0 || rect.height > 0 {
                    map.setVisibleMapRect(rect.insetBy(dx: -30, dy: -30),
                        edgePadding: UIEdgeInsets(top: 48, left: 40, bottom: 48, right: 40), animated: false)
                } else { map.setCenter(start, animated: false) }
            }
        }
        if markers {
            let first = MKPointAnnotation()
            first.coordinate = start
            first.title = "起点"
            cache.pins.append(first)
            if !live {
                let last = MKPointAnnotation()
                last.coordinate = finish
                last.title = "终点"
                cache.pins.append(last)
            }
            map.addAnnotations(cache.pins)
        }
    }
    static func dismantleUIView(_ view: MKMapView, coordinator: Coordinator) {
        view.delegate = nil
        view.showsUserLocation = false
    }
}
#endif
