import SwiftUI

func stopAccentColor(for stop: VPNStore.MasterStop, colorScheme: ColorScheme) -> Color {
    switch stop {
    case .off: OnePalette.tertiaryLabel
    case .dnsOnly: .orange
    case .fullSpeed: Color(red: 0.04, green: 0.52, blue: 0.96)
    case .fullMask: OnePalette.teal(for: colorScheme)
    }
}

/// Gray until connected, then the mode's own color; red when something went wrong.
func statusColor(
    for state: ConnectionState,
    stop: VPNStore.MasterStop,
    colorScheme: ColorScheme
) -> Color {
    switch state {
    case .disconnected: OnePalette.tertiaryLabel
    case .connecting: .secondary
    case .connected: stopAccentColor(for: stop, colorScheme: colorScheme)
    case .error: .red
    }
}

/// Status dot that pulses while connecting.
struct StatusDot: View {
    let state: ConnectionState
    let stop: VPNStore.MasterStop

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 9))
            .foregroundStyle(statusColor(for: state, stop: stop, colorScheme: colorScheme))
            .symbolEffect(.pulse, isActive: state.visualState == .connecting)
            .accessibilityHidden(true)
    }
}

/// Where the finger dots sit, as a diamond: Off (left), Safe DNS (top), Fast (right), Private (bottom).
struct CatsCradleLayout {
    let hitRadius: CGFloat
    private let dots: [CGPoint]

    init(size: CGSize, compact: Bool = false) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let reachX = min(compact ? 96 : 110, size.width * 0.34)
        let reachY = min(compact ? 54 : 84, size.height * 0.34)
        hitRadius = compact ? 36 : 44
        dots = [
            CGPoint(x: center.x - reachX, y: center.y),
            CGPoint(x: center.x, y: center.y - reachY),
            CGPoint(x: center.x + reachX, y: center.y),
            CGPoint(x: center.x, y: center.y + reachY)
        ]
    }

    func dot(for stop: VPNStore.MasterStop) -> CGPoint {
        dots[stop.rawValue]
    }

    /// Dots the band wraps for a stop, always starting from Off.
    func wrappedDots(for stop: VPNStore.MasterStop) -> [CGPoint] {
        Array(dots.prefix(stop.rawValue + 1))
    }

    func stop(near point: CGPoint) -> VPNStore.MasterStop? {
        VPNStore.MasterStop.allCases.first { stop in
            let dot = dot(for: stop)
            return hypot(point.x - dot.x, point.y - dot.y) <= hitRadius
        }
    }
}

/// Rubber-band mode switch. A closed elastic band wraps one to four finger dots;
/// drag it onto a dot, or tap a dot, to pick a mode.
struct CatsCradleSwitch: View {
    let currentStop: VPNStore.MasterStop
    var compact = false
    var identifierPrefix = "stop_"
    let onSelect: (VPNStore.MasterStop) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.appearsActive) private var appearsActive
    #else
    private let appearsActive = true
    #endif

    @GestureState private var isTouching = false
    /// Dot the band is hooked on mid-drag; nil when nothing is held.
    @State private var hookedStop: VPNStore.MasterStop?
    @State private var finger: CGPoint?
    @State private var snappedAt: Date?
    @State private var commits = 0

    private var shownStop: VPNStore.MasterStop { hookedStop ?? currentStop }

    private var isAnimating: Bool {
        !reduceMotion && (snappedAt != nil || (shownStop != .off && appearsActive))
    }

    private var frameInterval: TimeInterval {
        (snappedAt != nil || finger != nil) ? (1 / 60) : (1 / 30)
    }

    var body: some View {
        GeometryReader { geo in
            let layout = CatsCradleLayout(size: geo.size, compact: compact)
            ZStack {
                TimelineView(.animation(minimumInterval: frameInterval, paused: !isAnimating)) { timeline in
                    Canvas { context, _ in
                        draw(in: context, layout: layout, at: timeline.date)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                ForEach(VPNStore.MasterStop.allCases) { stop in
                    dotButton(for: stop, layout: layout)
                }
            }
            // Only the dots take touches, so the page still scrolls from anywhere else.
            .highPriorityGesture(dragGesture(layout: layout))
        }
        .onChange(of: isTouching) { _, touching in
            // Also runs when the system cancels the drag and onEnded never fires.
            guard !touching else { return }
            hookedStop = nil
            finger = nil
        }
        .onChange(of: shownStop) { snap() }
        .task(id: snappedAt) {
            guard snappedAt != nil else { return }
            try? await Task.sleep(for: .seconds(Twang.duration))
            if !Task.isCancelled { snappedAt = nil }
        }
        .sensoryFeedback(.selection, trigger: hookedStop) { _, new in
            new != nil && new != currentStop
        }
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: commits)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Protection mode")
        .accessibilityIdentifier("connectMasterControl")
    }

    /// Touches are handled by the drag gesture; the button adds the label, VoiceOver, and keyboard access.
    private func dotButton(for stop: VPNStore.MasterStop, layout: CatsCradleLayout) -> some View {
        let labelOffset: CGFloat = compact ? 22 : 28
        return Button {
            commit(stop)
        } label: {
            Text(stop.shortLabel)
                .font(compact ? .caption : .footnote)
                .fontWeight(stop == shownStop ? .bold : .medium)
                .foregroundStyle(stop.rawValue <= shownStop.rawValue ? .primary : .secondary)
                .fixedSize()
                .offset(y: stop == .dnsOnly ? -labelOffset : labelOffset)
                .frame(width: layout.hitRadius * 2, height: layout.hitRadius * 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer { Text(stop.shortLabel) }
        .help(stop.hint)
        .accessibilityAddTraits(stop == currentStop ? .isSelected : [])
        .accessibilityIdentifier(identifierPrefix + stop.testID)
        .position(layout.dot(for: stop))
    }

    private func dragGesture(layout: CatsCradleLayout) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, isTouching, _ in isTouching = true }
            .onChanged { value in
                finger = value.location
                if let stop = layout.stop(near: value.location) {
                    hookedStop = stop
                }
            }
            .onEnded { value in
                if let stop = layout.stop(near: value.location) {
                    commit(stop)
                }
            }
    }

    private func commit(_ stop: VPNStore.MasterStop) {
        guard stop != currentStop || stop == .off else { return }
        commits += 1
        snap()
        onSelect(stop)
    }

    private func snap() {
        if !reduceMotion { snappedAt = .now }
    }

    private func draw(in context: GraphicsContext, layout: CatsCradleLayout, at now: Date) {
        let scale: CGFloat = compact ? 0.78 : 1
        let accent = stopAccentColor(for: shownStop, colorScheme: colorScheme)
        let guide = Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.12)
        let wrapped = layout.wrappedDots(for: shownStop)
        let twang = Twang.offset(since: snappedAt, at: now) * scale

        // Faint diamond showing where the band can stretch.
        let diamond = Path { path in
            path.addLines(layout.wrappedDots(for: .fullMask))
            path.closeSubpath()
        }
        context.stroke(diamond, with: .color(guide), style: StrokeStyle(lineWidth: 1.6, dash: [4, 4.5]))

        if wrapped.count == 1 {
            let ring = Path(circleAt: wrapped[0], radius: max(14, 20 + twang * 0.35) * scale)
            context.stroke(ring, with: .color(accent), lineWidth: 4.5 * scale)
        } else {
            let strands = bandStrands(around: wrapped, twang: twang, scale: scale)
            let band = Path { path in
                path.move(to: strands[0].start)
                strands.forEach { path.addQuadCurve(to: $0.end, control: $0.control) }
                path.closeSubpath()
            }
            if wrapped.count > 2 {
                context.fill(band, with: .color(accent.opacity(0.14)))
            }
            // The band thins out as it stretches around more dots.
            let bandWidth = (6 - 0.6 * CGFloat(wrapped.count)) * scale
            context.stroke(
                band,
                with: .color(accent.opacity(0.92)),
                style: StrokeStyle(lineWidth: bandWidth, lineJoin: .round)
            )
            if !reduceMotion {
                let progress = now.timeIntervalSinceReferenceDate / 0.75
                let packet = strands[Int(progress) % strands.count].point(at: progress.truncatingRemainder(dividingBy: 1))
                context.fill(Path(circleAt: packet, radius: 4.6 * scale), with: .color(accent))
            }
        }

        if let finger, let first = wrapped.first, let last = wrapped.last {
            let pull = Path { path in
                for strand in [Strand(from: last, to: finger, sag: 5), Strand(from: finger, to: first, sag: 5)] {
                    path.move(to: strand.start)
                    path.addQuadCurve(to: strand.end, control: strand.control)
                }
            }
            context.stroke(
                pull,
                with: .color(accent.opacity(0.42)),
                style: StrokeStyle(lineWidth: 2.6 * scale, lineCap: .round)
            )
        }

        for stop in VPNStore.MasterStop.allCases {
            let center = layout.dot(for: stop)
            let isWrapped = stop.rawValue <= shownStop.rawValue
            let isShown = stop == shownStop
            let peg = Path(circleAt: center, radius: 12 * scale)
            context.fill(peg, with: .color(OnePalette.secondaryCardBackground))
            context.stroke(peg, with: .color(isWrapped ? accent : guide), lineWidth: (isShown ? 3 : 2) * scale)
            context.fill(
                Path(circleAt: center, radius: (isShown ? 5.8 : 3.4) * scale),
                with: .color(isWrapped ? accent : OnePalette.tertiaryLabel)
            )
        }
    }

    private func bandStrands(around dots: [CGPoint], twang: CGFloat, scale: CGFloat) -> [Strand] {
        dots.indices.map { index in
            // Two dots would flatten the band into a line, so its strands rest slightly apart.
            let rest: CGFloat = dots.count == 2 ? 9 * scale : 0
            return Strand(
                from: dots[index],
                to: dots[(index + 1) % dots.count],
                sag: rest + (index.isMultiple(of: 2) ? twang : -twang)
            )
        }
    }
}

/// Damped vibration of the band after it snaps onto a dot.
private enum Twang {
    static let duration: TimeInterval = 1.6

    static func offset(since start: Date?, at now: Date) -> CGFloat {
        guard let start else { return 0 }
        let elapsed = max(0, now.timeIntervalSince(start))
        guard elapsed < duration else { return 0 }
        return 9 * sin(34 * elapsed) * pow(0.08, elapsed)
    }
}

/// One stretch of band between two points, bowed sideways by `sag`.
private struct Strand {
    let start: CGPoint
    let control: CGPoint
    let end: CGPoint

    init(from start: CGPoint, to end: CGPoint, sag: CGFloat) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max(hypot(dx, dy), 1)
        self.start = start
        self.end = end
        control = CGPoint(
            x: (start.x + end.x) / 2 - dy / length * sag,
            y: (start.y + end.y) / 2 + dx / length * sag
        )
    }

    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
            y: u * u * start.y + 2 * u * t * control.y + t * t * end.y
        )
    }
}

private extension Path {
    init(circleAt center: CGPoint, radius: CGFloat) {
        self.init(ellipseIn: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
    }
}

private extension VPNStore.MasterStop {
    /// Fixed names for UI tests, so relabeling a mode doesn't break them.
    var testID: String {
        switch self {
        case .off: "off"
        case .dnsOnly: "dns"
        case .fullSpeed: "speed"
        case .fullMask: "mask"
        }
    }
}
