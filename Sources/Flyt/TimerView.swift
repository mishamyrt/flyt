import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

private let paper = Color(red: 0.974, green: 0.974, blue: 0.980)
private let ink = Color.primary
private let teal = Color(red: 0.13, green: 0.45, blue: 0.39)

struct TimerView: View {
    static let fullSize = CGSize(width: 388, height: 292)
    static let compactSize = CGSize(width: 208, height: 106)
    @ObservedObject var model: TimerModel
    let server: TimerServer
    let close: () -> Void
    let resize: (CGSize, Bool) -> Void
    private var compact = State(initialValue: false)
    private var controlsVisible = State(initialValue: false)
    private var hideTask = State<Task<Void, Never>?>(initialValue: nil)
    @Environment(\.colorScheme) private var scheme
    private var settings = State<SettingsPage?>(initialValue: nil)
    @State private var flowNameHovered = false
    @FocusState private var editingFlowName: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: TimerModel, server: TimerServer, close: @escaping () -> Void, resize: @escaping (CGSize, Bool) -> Void) {
        self.model = model
        self.server = server
        self.close = close
        self.resize = resize
    }

    private var session: Session { model.session }
    private var rest: Bool { session.phase == .rest }
    private var running: Bool { session.deadline != nil }
    private var focusAccent: Color { scheme == .dark ? Color(red: 0.46, green: 0.84, blue: 0.73) : teal }
    private var accent: Color { rest ? .white : focusAccent }
    private var breakBackground: Color { scheme == .dark ? Color(red: 0.09, green: 0.27, blue: 0.24) : teal }
    private var background: Color {
        if rest && settings.wrappedValue == nil {
            return breakBackground
        }
        return scheme == .dark ? Color(white: 0.115) : paper
    }
    private var primary: Color { rest ? .white : ink }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            background.ignoresSafeArea()
            if compact.wrappedValue {
                compactView
            } else if settings.wrappedValue != nil {
                SettingsView(preferences: $model.preferences, page: settings.projectedValue,
                             server: server, previewSound: model.playSound)
            } else {
                VStack(spacing: 0) {
                    phaseTitle
                        .padding(.top, 58)
                    TimelineView(.periodic(from: .now, by: running ? 0.5 : 3600)) { context in
                        let remaining = session.remaining(at: context.date)
                        let seconds = Int(ceil(remaining))
                        VStack(spacing: 0) {
                            Text(session.timeText(at: context.date))
                                .font(.system(size: 74, weight: .regular))
                                .monospacedDigit()
                                .frame(height: 84)
                                .accessibilityLabel("Time remaining")
                                .accessibilityValue("\(seconds / 60) minutes, \(seconds % 60) seconds")
                            periods(progress: 1 - remaining / session.duration)
                        }
                    }
                    playButton
                        .padding(.top, 20)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(primary)
                .frame(maxWidth: .infinity)
                HStack(spacing: 0) {
                    if session.started || rest || session.index > 0 {
                        iconButton("arrow.counterclockwise", "Reset cycle", size: 33, symbol: 15,
                                   tint: primary, fill: .clear) { model.reset() }
                    }
                    iconButton("slider.horizontal.3", "Session settings", size: 33, symbol: 15,
                               tint: primary, fill: .clear) { settings.wrappedValue = .settings }
                }
                .glassEffect(.regular, in: Capsule())
                .padding(9)
            }
        }
        .overlay(alignment: .topLeading) {
            if !compact.wrappedValue && settings.wrappedValue == nil {
                HStack(spacing: 0) {
                    windowButton("xmark", "Close window", action: close)
                    windowButton("rectangle", "Compact mode", action: toggleSize)
                }
                .padding(.leading, 10)
                .padding(.top, 10)
                .opacity(controlsVisible.wrappedValue ? 1 : 0)
                .allowsHitTesting(controlsVisible.wrappedValue)
                .accessibilityHidden(!controlsVisible.wrappedValue)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
        .allowsWindowActivationEvents(true)
        .onChange(of: size) { previous, size in
            resize(size, !reduceMotion && previous.width == size.width)
        }
        .onHover(perform: hover)
    }

    private var size: CGSize {
        if compact.wrappedValue { return Self.compactSize }
        if settings.wrappedValue != nil { return CGSize(width: Self.fullSize.width, height: 512) }
        return Self.fullSize
    }

    private func toggleSize() {
        compact.wrappedValue.toggle()
    }

    private func hover(_ inside: Bool) {
        hideTask.wrappedValue?.cancel()
        if inside {
            controlsVisible.wrappedValue = true
        } else {
            hideTask.wrappedValue = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                    controlsVisible.wrappedValue = false
                }
            }
        }
    }

    private func windowButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        iconButton(icon, label, size: 14, symbol: 7, weight: .bold, tint: background, fill: .gray.opacity(0.75), action: action)
            .padding(3)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var phaseTitle: some View {
        if rest {
            Text(session.phaseName)
                .font(.system(size: 20))
                .frame(height: 28)
        } else {
            TextField("Flow", text: $model.preferences.flowName)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
                .frame(width: 320, height: 28)
                .background(flowNameHovered || editingFlowName ? Color.gray.opacity(0.2) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .onHover { flowNameHovered = $0 }
                .focused($editingFlowName)
                .onSubmit { editingFlowName = false }
                .accessibilityLabel("Flow name")
        }
    }

    private var playButton: some View {
        iconButton(running ? "pause" : "play", running ? "Pause" : "Start", size: 42, symbol: 17,
                               tint: accent, fill: .clear) { model.toggle() }
            .glassEffect(.regular.tint(accent.opacity(0.16)).interactive(), in: Circle())
            .keyboardShortcut(editingFlowName ? nil : KeyboardShortcut(.space, modifiers: []))
    }

    private var compactView: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .leading) {
                    Text(rest || model.preferences.flowName.isEmpty ? session.phaseName : model.preferences.flowName)
                        .font(.system(size: 16))
                        .lineLimit(1)
                        .frame(maxWidth: 140, alignment: .leading)
                        .opacity(controlsVisible.wrappedValue ? 0 : 1)
                    windowButton("xmark", "Full size", action: toggleSize)
                        .opacity(controlsVisible.wrappedValue ? 1 : 0)
                        .allowsHitTesting(controlsVisible.wrappedValue)
                        .accessibilityHidden(!controlsVisible.wrappedValue)
                }
                .frame(height: 22)
                TimelineView(.periodic(from: .now, by: running ? 0.5 : 3600)) { context in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 0) {
                            Text(session.timeText(at: context.date))
                                .font(.system(size: 39, weight: .medium)).monospacedDigit()
                            Spacer(minLength: 0)
                            playButton
                        }
                        dots(progress: 1 - session.remaining(at: context.date) / session.duration)
                    }
                }
            }
            .padding(.leading, 15).padding(.top, 11).padding(.trailing, 11)
        }
        .foregroundStyle(primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func periods(progress: Double) -> some View {
        HStack(spacing: 10) {
            arrow(forward: false)
            dots(progress: progress)
            arrow(forward: true)
        }
        .frame(height: 22)
    }

    private func dots(progress: Double) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<session.rounds, id: \.self) { i in
                let active = session.started && i == session.index
                let done = i < session.index || (rest && !active && i == session.index)
                Capsule()
                    .fill(done ? accent : accent.opacity(rest ? 0.26 : 0.22))
                    .frame(width: active ? 40 : 12, height: 12)
                    .overlay(alignment: .leading) {
                        if active {
                            Rectangle().fill(accent)
                                .frame(width: 40 * progress)
                                .animation(running && !reduceMotion ? .linear(duration: 0.5) : nil, value: progress)
                        }
                    }
                    .clipShape(Capsule())
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: session.started)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Flow \(session.index + 1) of \(session.rounds)")
    }

    private func arrow(forward: Bool) -> some View {
        let first = !forward && !rest && session.index == 0
        return iconButton(forward ? "chevron.right" : "chevron.left",
                          forward ? "Next period" : "Previous period", size: 21, symbol: 10,
                          tint: primary, fill: primary.opacity(0.045)) { model.step(forward: forward) }
            .disabled(first || running)
            .opacity(running ? 0 : (first ? 0.22 : 1))
            .accessibilityHidden(running)
    }
}

@MainActor
private func iconButton(_ icon: String, _ label: String, size: CGFloat, symbol: CGFloat, weight: Font.Weight = .regular,
                        tint: Color,  fill: Color, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: icon)
            .font(.system(size: symbol, weight: weight))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
    .help(label)
}

private enum SettingsPage: String {
    case settings = "Settings"
    case notifications = "Notifications"
    case launch = "Launch"
    case appearance = "Appearance"
    case server = "Server"
}

private struct SettingsView: View {
    @Binding var preferences: Preferences
    @Binding var page: SettingsPage?
    @ObservedObject var server: TimerServer
    let previewSound: (CompletionSound) -> Void

    var body: some View {
        let current = page ?? .settings
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                iconButton("chevron.left", "Back", size: 34, symbol: 15, tint: ink, fill: .clear) {
                    page = current == .settings ? nil : .settings
                }
                .glassEffect(.regular.interactive(), in: Circle())
                .keyboardShortcut(.escape, modifiers: [])
                Text(current.rawValue).font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            divider
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch current {
                    case .settings: overview
                    case .notifications: notifications
                    case .launch: launch
                    case .appearance: appearance
                    case .server: serverSettings
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .id(current)
        }
        .foregroundStyle(ink)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("Session") {
                row("Flow Duration") {
                    menu("\(preferences.focus) min") {
                        choices([1, 5, 15, 20, 25, 30, 45, 50, 60], $preferences.focus, "min")
                    }
                }
                divider
                row("Break Duration") {
                    menu("\(preferences.shortBreak), \(preferences.longBreak) min") {
                        Menu("Short break") { choices([1, 3, 5, 10, 15], $preferences.shortBreak, "min") }
                        Menu("Long break") { choices([5, 10, 15, 20, 30, 45, 60], $preferences.longBreak, "min") }
                    }
                }
                divider
                row("Cycle") {
                    menu("\(preferences.rounds) flows") { choices(Array(1...8), $preferences.rounds, "flows") }
                }
                divider
                switchRow("Start Breaks Automatically", $preferences.autoBreak)
                divider
                switchRow("Start Flows Automatically", $preferences.autoFocus)
            }
            section("General") {
                navigationRow(.notifications, icon: "bell")
                divider
                navigationRow(.launch, icon: "power")
                divider
                navigationRow(.appearance, icon: "circle.lefthalf.filled")
                divider
                navigationRow(.server, icon: "network")
            }
        }
    }

    private var notifications: some View {
        VStack(spacing: 24) {
            card {
                switchRow("Notifications", $preferences.playCompletionSound)
                Slider(value: $preferences.completionVolume, in: 0...1) {
                    Text("Volume")
                }
                .labelsHidden()
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .disabled(!preferences.playCompletionSound)
            }
            card {
                soundRow("Flow Complete", $preferences.flowSound)
                divider
                soundRow("Break Complete", $preferences.breakSound)
            }
        }
    }

    private var launch: some View {
        card {
            switchRow("Show Window at Launch", $preferences.showWindowAtLaunch)
            divider
            switchRow("Reset Cycle at Launch", $preferences.resetCycleAtLaunch)
            divider
            switchRow("Start Timer at Launch", $preferences.startTimerAtLaunch)
        }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 16) {
            card {
                row("Theme") {
                    menu(preferences.theme.rawValue.capitalized) {
                        choices(AppTheme.allCases, $preferences.theme) { $0.rawValue.capitalized }
                    }
                    .accessibilityLabel("Theme")
                    .accessibilityValue(preferences.theme.rawValue.capitalized)
                }
            }
            section("Menu Bar") {
                switchRow("Show Colored Icon During Break", $preferences.showColoredBreakIcon)
            }
        }
    }

    private var serverSettings: some View {
        VStack(spacing: 16) {
            card {
                switchRow("Enable Server", Binding(get: { server.enabled }, set: server.setEnabled))
            }
            switch server.status {
            case .off:
                EmptyView()
            case .starting:
                ProgressView().accessibilityLabel("Starting server")
            case .listening(let url):
                if let url {
                    if let image = qrCode(for: url) {
                        Image(decorative: image, scale: 1)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 192, height: 192)
                            .padding(18)
                            .background(.white, in: RoundedRectangle(cornerRadius: 16))
                    }
                    Text("Scan the QR code on a device connected to the same network.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("Copy Timer Address") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(url.absoluteString, forType: .string)
                    }
                } else {
                    Text("Connect this Mac to Wi-Fi or Ethernet to get a QR code.")
                        .foregroundStyle(.secondary)
                }
            case .failed(let reason):
                Text("Couldn’t start the server. \(reason)")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func qrCode(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }

    private var divider: some View { Divider().opacity(0.5) }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 16)
            card(content: content)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Color(red: 0.3335, green: 0.5397, blue: 0.4913))
            .background(ink.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
    }

    private func navigationRow(_ destination: SettingsPage, icon: String) -> some View {
        Button {
            page = destination
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 16)
                Text(destination.rawValue)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(destination.rawValue)
    }

    private func switchRow(_ label: String, _ value: Binding<Bool>) -> some View {
        row(label) { Toggle(label, isOn: value).labelsHidden() }
    }

    private func soundRow(_ label: String, _ sound: Binding<CompletionSound>) -> some View {
        row(label) {
            menu(sound.wrappedValue.rawValue.capitalized) {
                choices(CompletionSound.allCases, sound, onSelect: previewSound) { $0.rawValue.capitalized }
            }
            .accessibilityLabel(label)
            .accessibilityValue(sound.wrappedValue.rawValue.capitalized)
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack { Text(label); Spacer(); content() }
            .font(.system(size: 13)).padding(.horizontal, 16).frame(height: 44)
    }

    private func menu<Content: View>(_ value: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            Text(value)
                .foregroundStyle(ink)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(ink.opacity(0.10), in: Capsule())
                .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private func choices(_ values: [Int], _ binding: Binding<Int>, _ unit: String) -> some View {
        choices(values, binding) { "\($0) \(unit)" }
    }

    private func choices<Value: Hashable>(_ values: [Value], _ selection: Binding<Value>,
                                          onSelect: ((Value) -> Void)? = nil,
                                          title: @escaping (Value) -> String) -> some View {
        ForEach(values, id: \.self) { value in
            Button {
                selection.wrappedValue = value
                onSelect?(value)
            } label: {
                if selection.wrappedValue == value {
                    Label(title(value), systemImage: "checkmark")
                } else {
                    Text(title(value))
                }
            }
        }
    }
}

struct StatusBadge: View {
    let time: String
    let isBreak: Bool

    var body: some View {
        Text(time)
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(isBreak ? .white : .black)
            .frame(width: 50, height: 18)
            .background(isBreak ? teal : .black.opacity(0.08), in: Capsule())
            .overlay { Capsule().strokeBorder(.black.opacity(isBreak ? 0 : 0.3), lineWidth: 0.7) }
    }
}
