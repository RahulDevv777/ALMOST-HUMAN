import SwiftUI
import AlmostHumanCore
import AlmostHumanMac

/// What floats on screen: the orb alone. Click her and her options slide out to the left (Voice, Settings, a box to
/// type to her); click her again or move away and they slide back in. A yes/no card, a warning or a notice shows only while there is one.
struct OverlayView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var assistant: TurnCoordinator
    @ObservedObject var confirmer: OverlayConfirmer
    @ObservedObject var typeBox: TypeBoxModel
    @FocusState private var boxFocus: Bool
    /// Opens a page of the dashboard.
    var open: (DashPage) -> Void = { _ in }
    @State private var typed = ""
    @FocusState private var typing: Bool
    /// The options are slid out.
    @State private var shown = false
    @State private var near = false
    /// She was clicked: the options are out.
    @State private var clicked = false

    /// Typed words are never lost to a closing slide.
    private var wantsOptions: Bool { clicked || !typed.isEmpty }
    /// The window is always this wide, so it never has to change size while things slide (a size change flickered).
    static let width: CGFloat = 18 + 150 + 18 + 10 + Self.stackWidth
    /// The three buttons and the type bar share this width, so their edges line up.
    static let stackWidth: CGFloat = 170

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            notices
            HStack(alignment: .center, spacing: 10) {
                options
                    .opacity(shown ? 1 : 0)
                    .offset(x: shown ? 0 : 40)
                    .allowsHitTesting(shown)
                OrbView(state: assistant.state, level: assistant.level, waiting: confirmer.question != nil, mood: OrbMood.read(assistant.heard))
                    .frame(width: 150, height: 150)
                    .onTapGesture { clicked.toggle() }
            }
        }
        .padding(18)
        .frame(width: Self.width, alignment: .trailing)
        .background(MouseNear(near: $near, optionsOut: shown || wantsOptions))
        .onChange(of: wantsOptions) { _, wants in
            withAnimation(wants ? .easeOut(duration: 0.28) : .easeIn(duration: 0.24)) { shown = wants }
            if !wants { typing = false }
        }
        // Moving away closes them (typed words keep them open).
        .onChange(of: near) { _, isNear in if !isNear { clicked = false } }
    }

    /// Only what needs to be seen: a notice, a warning, and a question she is waiting on.
    @ViewBuilder private var notices: some View {
        let status = model.status, news = model.agentNews.notice
        var error: String? { if case .error(let e) = assistant.state { e } else { nil } }
        if status != nil || news != nil || error != nil || confirmer.question != nil || typeBox.question != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                if let news { Text(news).font(.caption.weight(.semibold)) }
                if let error { Text(error).font(.callout).foregroundStyle(.red) }
                if let q = typeBox.question {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(q, systemImage: "keyboard").font(.callout.weight(.semibold))
                        TextField("Type here", text: $typeBox.text)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
                            .autocorrectionDisabled()
                            .focused($boxFocus)
                            .onSubmit { typeBox.done() }
                            .onExitCommand { typeBox.cancel() }
                            .onAppear { DispatchQueue.main.async { boxFocus = true } }
                        HStack {
                            Button("Done") { typeBox.done() }.keyboardShortcut(.defaultAction)
                                .disabled(typeBox.text.trimmingCharacters(in: .whitespaces).isEmpty)
                            Button("Cancel") { typeBox.cancel() }
                        }
                    }
                    .padding(8).background(.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                }
                if let q = confirmer.question {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(q).font(.callout.weight(.semibold))
                        HStack {
                            Button("Allow") { confirmer.answer(true) }.keyboardShortcut(.defaultAction)
                            Button("No") { confirmer.answer(false) }
                        }
                    }
                    .padding(8).background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(10)
            .frame(width: 260, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var options: some View {
        VStack(spacing: 7) {
            // Three small ovals close together, centred over the bar: first button's left edge and last button's right edge
            // are exactly the bar's edges.
            HStack(spacing: 7) {
                glassButton("Voice", "waveform") { open(.voice) }
                glassButton("Settings", "gearshape") { open(.brains) }
                glassButton("Put away", "xmark") { assistant.dismiss() }
            }
            HStack(spacing: 6) {
                Image(systemName: "keyboard").font(.system(size: 11, weight: .medium)).foregroundStyle(Glass.ink.opacity(0.55))
                TextField("Type to \(model.config.persona.name)…", text: $typed)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Glass.ink)
                    .focused($typing)
                    .onSubmit {
                        let t = typed; typed = ""
                        if !t.trimmingCharacters(in: .whitespaces).isEmpty { Task { await assistant.submitTyped(t) } }
                    }
                    .onExitCommand { typed = ""; typing = false }
            }
            .padding(.horizontal, 12)
            .frame(width: Self.stackWidth, height: 30)
            .glassBody(cornerRadius: 15)
        }
        .frame(width: Self.stackWidth)
    }

    private func glassButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: icon).font(.system(size: 12.5, weight: .medium)).frame(height: 15)
                Text(title).font(.system(size: 8, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(Glass.ink)
            .frame(width: 52, height: 36)
        }
        .buttonStyle(GlassPress())
        .accessibilityLabel(title)
    }
}

/// The look of the buttons: milky frosted glass, a soft light from above, and a thin pastel edge (blue to pink).
private enum Glass {
    static let ink = Color(red: 0.17, green: 0.17, blue: 0.23)
}

private extension View {
    func glassBody(cornerRadius: CGFloat) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(LinearGradient(colors: [.white.opacity(0.78), .white.opacity(0.42)], startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(LinearGradient(colors: [Color(red: 0.62, green: 0.75, blue: 1.0).opacity(0.8), .white.opacity(0.7), Color(red: 1.0, green: 0.68, blue: 0.84).opacity(0.8)],
                                                  startPoint: .leading, endPoint: .trailing), lineWidth: 1.2)
            }
            .shadow(color: Color(red: 0.4, green: 0.45, blue: 0.8).opacity(0.22), radius: 8, y: 4)
        }
    }
}

private struct GlassPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .glassBody(cornerRadius: 18)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Whether the mouse is near her: over this window, or within about 5 cm of the orb (the same range her eyes follow it
/// in). Read from where the mouse is, so it works even when Almost Human is not the app in front. Leaving counts only after
/// five seconds, so the options don't snap shut while you look away for a moment.
private struct MouseNear: NSViewRepresentable {
    @Binding var near: Bool
    /// The options are out (or on their way out).
    var optionsOut: Bool
    func makeNSView(context: Context) -> NSView { let v = NSView(); context.coordinator.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { context.coordinator.view = v; context.coordinator.binding = $near; context.coordinator.optionsOut = optionsOut }
    func makeCoordinator() -> Watcher { Watcher($near) }

    static let patience = 5.0

    /// The orb sits in the bottom right of the window, 18 points in, 150 across.
    static func range(of window: NSWindow) -> (centre: CGPoint, radius: Double) {
        let centre = CGPoint(x: window.frame.maxX - 18 - 75, y: window.frame.minY + 18 + 75)
        let screen = window.screen ?? NSScreen.main
        var mm = 0.0
        if let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID { mm = CGDisplayScreenSize(id).width }
        return (centre, OrbGaze.radius(pointsWide: Double(screen?.frame.width ?? 0), millimetresWide: mm))
    }

    @MainActor final class Watcher {
        weak var view: NSView?
        var binding: Binding<Bool>
        var optionsOut = false
        private var timer: Timer?
        private var outSince: Date?
        private var monitors: [Any] = []
        init(_ b: Binding<Bool>) {
            binding = b
            // The window is wider than what shows. While the options are in, the empty strip beside the orb lets clicks
            // through to what is under it; it is checked on every mouse move, before a click can land.
            if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.letThrough() }
            }) { monitors.append(g) }
            if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] e in
                MainActor.assumeIsolated { self?.letThrough() }
                return e
            }) { monitors.append(l) }
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
        private func letThrough() {
            guard let window = view?.window, window.isVisible else { return }
            let mouse = NSEvent.mouseLocation, f = window.frame
            let orbLeft = f.maxX - 18 - 150 - 8
            // Beside the orb, in her own row: nothing there while the options are in.
            let strip = mouse.x < orbLeft && mouse.y < f.minY + 18 + 150 + 18
            let pass = strip && !optionsOut
            if window.ignoresMouseEvents != pass { window.ignoresMouseEvents = pass }
        }
        private func tick() {
            // The view is gone: stop watching.
            if view == nil {
                timer?.invalidate(); timer = nil
                monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
                return
            }
            letThrough()
            guard let window = view?.window, window.isVisible else {
                view?.window?.ignoresMouseEvents = false
                if binding.wrappedValue { binding.wrappedValue = false }
                return
            }
            let mouse = NSEvent.mouseLocation
            let r = MouseNear.range(of: window)
            let distance = ((mouse.x - r.centre.x) * (mouse.x - r.centre.x) + (mouse.y - r.centre.y) * (mouse.y - r.centre.y)).squareRoot()
            if NSMouseInRect(mouse, window.frame, false) || distance <= r.radius {
                outSince = nil; if !binding.wrappedValue { binding.wrappedValue = true }
            } else if binding.wrappedValue {
                let since = outSince ?? Date(); outSince = since
                if Date().timeIntervalSince(since) >= MouseNear.patience { binding.wrappedValue = false; outSince = nil }
            }
        }
    }
}

/// Says when its content wants another size.
private final class ResizingHost<Content: View>: NSHostingView<Content> {
    var resized: (@MainActor () -> Void)?
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        // After the layout that is under way, so the new size can be measured.
        DispatchQueue.main.async { [weak self] in self?.resized?() }
    }
}

/// A floating panel above every app and Space, never in screenshots.
final class OverlayPanel: NSPanel {
    /// Only the intrinsic size measures after being off screen; with `preferredContentSize` it is 0 by 0 (BUG-44).
    /// `growsUp`: the panel follows its content's size, keeping its bottom-right corner where it is.
    init(content: some View, growsUp: Bool = false) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = Panels.everywhere
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        sharingType = .none
        hidesOnDeactivate = false
        let host = ResizingHost(rootView: content)
        host.sizingOptions = .intrinsicContentSize
        if growsUp { host.resized = { [weak self] in self?.refit() } }
        contentView = host
    }

    private func refit() {
        guard let size = contentView?.fittingSize, size != frame.size else { return }
        setFrame(NSRect(x: frame.maxX - size.width, y: frame.minY, width: size.width, height: size.height), display: true)
    }

    override var canBecomeKey: Bool { true }

    /// Top-right of the main screen, for the agents' corner.
    func placeTop() {
        guard let f = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame else { return }
        let size = contentView?.fittingSize ?? frame.size
        setFrame(NSRect(x: f.maxX - size.width - 12, y: f.maxY - size.height - 12, width: size.width, height: size.height), display: true)
    }

    /// Bottom-right of the screen the mouse is on.
    func place() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let f = screen?.visibleFrame else { return }
        let size = contentView?.fittingSize ?? frame.size
        setFrame(NSRect(x: f.maxX - size.width - 16, y: f.minY + 16, width: size.width, height: size.height), display: true)
    }
}
