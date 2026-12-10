import SwiftUI
import Combine

extension Notification.Name {
    /// Posted (object: WindowAction.rawValue) whenever Louver performs an action, so the
    /// welcome window's "Try it" step can tick off what the user has tried.
    static let louverDidPerformAction = Notification.Name("LouverDidPerformAction")
}

/// First-run experience: what Louver does (with a live demo), granting Accessibility
/// access, and trying the real shortcuts.
struct OnboardingView: View {
    @ObservedObject var permissions: PermissionsManager
    var conflicts: ConflictDetector?
    var onDone: () -> Void

    enum Step: Int, CaseIterable { case welcome, permission, tryIt }
    @State private var step: Step

    /// Debug renders only: show the finished "Try it" step with confetti.
    var previewCelebration = false

    init(permissions: PermissionsManager, conflicts: ConflictDetector? = nil, initialStep: Int = 0,
         previewCelebration: Bool = false, onDone: @escaping () -> Void) {
        self.previewCelebration = previewCelebration
        self.permissions = permissions
        self.conflicts = conflicts
        self.onDone = onDone
        _step = State(initialValue: Step(rawValue: initialStep) ?? .welcome)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch step {
                case .welcome: WelcomeStep().transition(pageTransition)
                case .permission: PermissionStep(permissions: permissions).transition(pageTransition)
                case .tryIt: TryItStep(conflicts: conflicts, previewCelebration: previewCelebration).transition(pageTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footer
        }
        .frame(width: 640, height: 600)
        .onAppear {
            launchAtLogin.refresh()
            if UserDefaults.standard.bool(forKey: Self.completedKey) { openAtLogin = launchAtLogin.isEnabled }
        }
        .background(OnboardingBackground())
        .onChange(of: permissions.isTrusted) { trusted in
            // Move on by itself the moment access is granted.
            if trusted && step == .permission {
                // System Settings is in front at this point: come back, so the next page is seen.
                if let window = AppSwitcher.practiceWindow, window.isVisible { NSApp.bringToFront(window) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { go(to: .tryIt) }
            }
        }
    }

    private var pageTransition: AnyTransition {
        reduceMotion ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .offset(x: 24)), removal: .opacity.combined(with: .offset(x: -24)))
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var launchAtLogin = LaunchAtLogin()
    /// "Open at Login" on the last page: checked on first run, otherwise the current setting.
    @State private var openAtLogin = true
    private static let completedKey = "welcomeCompleted"

    private func finish(then next: () -> Void) {
        // Only change the login item if the checkbox differs from the real setting.
        if openAtLogin != launchAtLogin.isEnabled {
            launchAtLogin.set(openAtLogin)
            // The window is about to close: a failure has to be said somewhere.
            if let problem = launchAtLogin.errorMessage {
                Toast.show("Open at Login couldn’t be turned \(openAtLogin ? "on" : "off"). \(problem)", symbol: "exclamationmark.triangle")
            }
        }
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        next()
    }

    /// After the welcome page: straight to trying it when access is already there.
    private var stepAfterWelcome: Step { permissions.isTrusted ? .tryIt : .permission }

    private func go(to newStep: Step) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { step = newStep }
    }

    private var footer: some View {
        HStack {
            if step != .welcome {
                Button("Back") { go(to: Step(rawValue: step.rawValue - 1) ?? .welcome) }
                    .controlSize(.large)
            }
            Spacer()
            HStack(spacing: 7) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule()
                        .fill(s == step ? Color.primary.opacity(0.85) : Color.primary.opacity(0.32))
                        .frame(width: s == step ? 18 : 7, height: 7)
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: step)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Spacer()
            primaryButton
        }
        .frame(height: 36)
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch step {
        case .welcome:
            Button("Get Started") { go(to: stepAfterWelcome) }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        case .permission:
            if permissions.isTrusted {
                Button("Continue") { go(to: .tryIt) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            } else {
                Button("Open System Settings") { permissions.openAccessibilitySettings() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        case .tryIt:
            HStack(spacing: 14) {
                Toggle("Open at Login", isOn: $openAtLogin)
                    .toggleStyle(.checkbox)
                Button("Done") { finish(then: onDone) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: - Step 1: Welcome

private struct WelcomeStep: View {
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            SnapDemoView()
            Text("Welcome to Louver")
                .font(.system(size: 32, weight: .bold))
                .padding(.top, 28)
            Text(AppInfo.tagline)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40)
    }
}

/// A miniature desktop where a window snaps around in time with the matching keys.
struct SnapDemoView: View {
    private struct Move {
        let frame: CGRect          // unit rect within the desktop's usable area
        let action: WindowAction
        let caption: String

        /// Key labels from the user's actual shortcut, e.g. ["Right ⌥", "←"].
        @MainActor var keys: [String] {
            guard let binding = AppSettings.shared.binding(for: action) else { return [] }
            return [binding.trigger.symbol, binding.keyDisplay]
        }
    }

    private let moves: [Move] = [
        Move(frame: CGRect(x: 0, y: 0, width: 0.5, height: 1), action: .leftHalf, caption: "Left half"),
        Move(frame: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), action: .rightHalf, caption: "Right half"),
        Move(frame: CGRect(x: 0, y: 0, width: 1, height: 1), action: .fill, caption: "Fill the screen"),
        Move(frame: CGRect(x: 0.2, y: 0.14, width: 0.6, height: 0.72), action: .center, caption: "Center"),
    ]

    @State private var index = 0
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let timer = Timer.publish(every: 1.7, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 18) {
            desktop
            HStack(spacing: 8) {
                ForEach(Array(moves[index].keys.enumerated()), id: \.offset) { _, key in
                    LargeKeyCap(key, pressed: pressed)
                }
                Text(moves[index].caption)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 150, alignment: .leading)
                    .padding(.leading, 6)
            }
            .id(index)
            .transition(.opacity)
        }
        .onReceive(timer) { _ in if !reduceMotion { advance() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A window snapping to the left half, the right half, filling the screen, then centering.")
    }

    private var desktop: some View {
        let size = CGSize(width: 400, height: 250)
        let menuBar: CGFloat = 12, inset: CGFloat = 6
        let area = CGRect(x: inset, y: menuBar + inset, width: size.width - inset * 2, height: size.height - menuBar - inset * 2)
        let f = moves[index].frame
        let rect = CGRect(x: area.minX + f.minX * area.width, y: area.minY + f.minY * area.height,
                          width: f.width * area.width, height: f.height * area.height).insetBy(dx: 2, dy: 2)

        return ZStack(alignment: .topLeading) {
            // Wallpaper in the icon's sky blue.
            LinearGradient(colors: [Color(red: 0.36, green: 0.78, blue: 1.0), Color(red: 0.12, green: 0.40, blue: 0.96)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.white.opacity(0.28), .clear], center: .topLeading, startRadius: 0, endRadius: 320)
            Rectangle().fill(.white.opacity(0.18)).frame(height: menuBar)
            HStack(spacing: 5) {
                Image(systemName: "apple.logo").font(.system(size: 7, weight: .bold))
                Capsule().fill(.white.opacity(0.6)).frame(width: 22, height: 3)
                Capsule().fill(.white.opacity(0.35)).frame(width: 16, height: 3)
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.leading, 8).frame(height: menuBar)

            MiniWindow()
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }

    private func advance() {
        withAnimation(.easeOut(duration: 0.08)) { pressed = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
                index = (index + 1) % moves.count
                pressed = false
            }
        }
    }
}

/// A tiny app window: title bar with traffic lights, a sidebar and some content lines.
private struct MiniWindow: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 6, height: 6)
                Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 6, height: 6)
                Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 6, height: 6)
                Spacer()
            }
            .padding(.horizontal, 7)
            .frame(height: 16)
            .background(Color(nsColor: .windowBackgroundColor))
            HStack(spacing: 0) {
                Rectangle().fill(Color(nsColor: .underPageBackgroundColor)).frame(width: 34)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(0..<6, id: \.self) { i in
                        Capsule().fill(Color.secondary.opacity(i == 0 ? 0.45 : 0.2))
                            .frame(height: i == 0 ? 5 : 3.5)
                            .padding(.trailing, CGFloat([0, 20, 6, 30, 12, 40][i]))
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
    }
}

/// A big, physical-looking key with a pressed state.
struct LargeKeyCap: View {
    let label: String
    var pressed = false

    init(_ label: String, pressed: Bool = false) {
        self.label = label
        self.pressed = pressed
    }

    var body: some View {
        Text(label)
            .font(.system(size: 15, weight: .medium, design: .rounded))
            .padding(.horizontal, 12)
            .frame(minWidth: 38, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlColor))
                    .shadow(color: .black.opacity(pressed ? 0.1 : 0.28), radius: 0, x: 0, y: pressed ? 0.5 : 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(pressed ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: pressed ? 1.5 : 0.5)
            )
            .offset(y: pressed ? 1.5 : 0)
    }
}

// MARK: - Step 2: Permission

private struct PermissionStep: View {
    /// What System Settings calls the Accessibility list on this macOS version.
    static var listName: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "Device Control and Data Access" : "Accessibility"
    }

    @ObservedObject var permissions: PermissionsManager
    @State private var waitingLong = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            SettingsToggleMock(isOn: permissions.isTrusted)

            Text(permissions.isTrusted ? "You’re all set" : "Allow Louver to arrange your windows")
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 34)
                .animation(.none, value: permissions.isTrusted)

            Group {
                if permissions.isTrusted {
                    Label("Access granted", systemImage: "checkmark.circle.fill")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.green)
                } else {
                    Text("In System Settings, switch on **Louver** under \(Self.listName).")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 10)
            .frame(maxWidth: 540)

            if !permissions.isTrusted {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for access")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 18)

                Label("Louver watches for its own shortcuts. It never records or sends what you type.", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 14)

                if waitingLong {
                    staleHelp.padding(.top, 16).transition(.opacity)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
        .task {
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            withAnimation { waitingLong = true }
        }
    }

    /// macOS ties the switch to the app's code signature, so after an update or rebuild an
    /// old entry can look "on" without applying. Removing and re-adding it fixes that.
    private var staleHelp: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "questionmark.circle.fill")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("If Louver is already on, remove it from the list with −, then add it again with +.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Button("Show Louver in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    Button("Add Louver to the List") { permissions.showSystemPrompt() }
                }
                .buttonStyle(.link)
            }
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: 470, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

/// A miniature of the System Settings row the user needs to switch on. While waiting, the
/// switch demonstrates flipping on; once access is granted it stays on.
private struct SettingsToggleMock: View {
    let isOn: Bool
    @State private var demoOn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let timer = Timer.publish(every: 1.4, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(PermissionStep.listName).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()
            row(icon: Image(systemName: "app.dashed"), name: "Other App", on: true, highlight: false)
            Divider().padding(.leading, 50)
            row(icon: Image(nsImage: LouverLogo.tile(26)), name: "Louver", on: isOn || demoOn, highlight: true)
        }
        .frame(width: 380)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        .accessibilityHidden(true)
        .onAppear { if reduceMotion { demoOn = true } }
        .onReceive(timer) { _ in
            guard !isOn, !reduceMotion else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { demoOn.toggle() }
        }
    }

    private func row(icon: Image, name: String, on: Bool, highlight: Bool) -> some View {
        HStack(spacing: 10) {
            icon.resizable().frame(width: 26, height: 26).foregroundStyle(.secondary)
            Text(name).fontWeight(highlight ? .semibold : .regular)
            Spacer()
            // A drawn switch (not a real Toggle) so it can't be clicked by mistake.
            Capsule()
                .fill(on ? Color.accentColor : Color.secondary.opacity(0.3))
                .frame(width: 38, height: 22)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5).padding(2)
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(highlight ? Color.accentColor.opacity(0.08) : .clear)
    }
}

// MARK: - Step 3: Try it

private struct TryItStep: View {
    var conflicts: ConflictDetector?
    private struct Challenge: Identifiable {
        let id: String
        let title: String
        let detail: String?
        /// The shortcut shown (read from the user's actual settings).
        let shown: WindowAction
        let actions: Set<WindowAction>
    }

    private let challenges: [Challenge] = [
        Challenge(id: "snap", title: "Snap this window to a side", detail: nil, shown: .leftHalf,
                  actions: [.leftHalf, .rightHalf, .topHalf, .bottomHalf]),
        Challenge(id: "switch", title: "Open the App Switcher", detail: "Let go to close it. You’ll stay here.",
                  shown: .nextApp, actions: [.nextApp, .previousApp]),
        Challenge(id: "center", title: "Center the window", detail: nil, shown: .center, actions: [.center]),
    ]

    /// Watched, so the keys shown on this page follow a change made from it (Use Caps Lock).
    @ObservedObject private var settings = AppSettings.shared
    @State private var done: Set<String> = []
    /// When the confetti started (nil = not celebrating).
    @State private var celebration: Date?
    /// Debug renders only: start with everything done and the confetti mid-flight.
    var previewCelebration = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Image(systemName: done.count == challenges.count ? "checkmark.seal.fill" : "keyboard")
                .font(.system(size: 46, weight: .regular))
                .foregroundStyle(done.count == challenges.count ? AnyShapeStyle(Color.green) : AnyShapeStyle(Color.primary.opacity(0.8)))
                .contentTransition(.identity)

            Text(done.count == challenges.count ? "Louver is ready" : "Try it now")
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 18)
            Text(done.count == challenges.count
                 ? "Click the Louver icon in the menu bar any time for more."
                 : "Try each one. \(settings.normalShortcutSide.title) ⌘ and ⌥ keep their usual macOS shortcuts.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            VStack(spacing: 0) {
                ForEach(challenges) { challenge in
                    HStack(spacing: 12) {
                        Image(systemName: done.contains(challenge.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(done.contains(challenge.id) ? Color.green : Color.secondary.opacity(0.5))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(challenge.title)
                                .foregroundStyle(done.contains(challenge.id) ? .secondary : .primary)
                            if let detail = challenge.detail {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let binding = AppSettings.shared.binding(for: challenge.shown) {
                            ShortcutCaps(binding: binding)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    if challenge.id != challenges.last?.id { Divider().padding(.leading, 50) }
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
            .frame(maxWidth: 480)
            .padding(.top, 26)

            if let conflicts {
                ConflictNotice(conflicts: conflicts).padding(.top, 14)
            }
            // The two things the list above can't teach: the keyboard picture and the mouse.
            Text("Hold \(settings.mouseTrigger.symbol) to see its shortcuts, or drag a window to a screen edge.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
            // On keyboards where ⌥ types everyday letters (€, ą, @…), say up front that
            // Louver's key can be changed, before it gets in the way of typing.
            if KeyboardLayout.typesLettersWithOption, settings.groupTrigger(for: .snapping) == .rightOption {
                // One click, here, before it has cost anyone a character: no trip to Settings.
                HStack(spacing: 10) {
                    Text("Your keyboard types characters such as € or @ with Right ⌥.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Use Caps Lock Instead") { settings.setGroupTrigger(.capsLock, for: .snapping) }
                }
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if let celebration {
                ConfettiView(start: celebration)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .onAppear {
            // Practise the switcher here without being taken out of the tour.
            AppSwitcher.practiceMode = true
            if previewCelebration {
                done = Set(challenges.map(\.id))
                // Debug renders capture ~1.5 s after appearing: show the burst at its peak.
                celebration = Date().addingTimeInterval(0.6)
            }
        }
        .onDisappear { AppSwitcher.practiceMode = false }
        .onReceive(NotificationCenter.default.publisher(for: .louverDidPerformAction)) { note in
            guard let raw = note.object as? String, let action = WindowAction(rawValue: raw) else { return }
            let before = done.count
            for challenge in challenges where challenge.actions.contains(action) {
                _ = withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { done.insert(challenge.id) }
            }
            if before < challenges.count && done.count == challenges.count { celebrate() }
        }
    }

    /// Everything's done: confetti (unless Reduce Motion is on) and a light trackpad tap.
    private func celebrate() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let start = Date()
        celebration = start
        DispatchQueue.main.asyncAfter(deadline: .now() + ConfettiView.duration) {
            if celebration == start { withAnimation(.easeOut(duration: 0.3)) { celebration = nil } }
        }
    }
}

/// Confetti from two cannons in the bottom corners. Each piece arcs up, flutters (a 3-D
/// flip, drawn by squashing it), spins and falls under gravity, then fades out. Drawn
/// with Canvas + TimelineView, so it's a single view, cheap and smooth at 120 Hz.
struct ConfettiView: View {
    static let duration: TimeInterval = 3.6

    let start: Date
    @State private var pieces: [Piece] = ConfettiView.makePieces()

    struct Piece {
        var fromLeft: Bool
        var angle: Double        // launch angle, radians from horizontal
        var speed: Double        // points per second
        var delay: Double
        var spin: Double         // radians per second
        var flip: Double         // flutter speed
        var size: CGSize
        var round: Bool
        var color: Color
    }

    private static let palette: [Color] = [
        Color(red: 0.16, green: 0.50, blue: 1.0), Color(red: 0.38, green: 0.78, blue: 1.0),
        Color(red: 1.0, green: 0.62, blue: 0.30), Color(red: 1.0, green: 0.36, blue: 0.47),
        Color(red: 0.20, green: 0.80, blue: 0.45), Color(red: 1.0, green: 0.80, blue: 0.20),
        Color(red: 0.62, green: 0.40, blue: 1.0),
    ]

    private static func makePieces() -> [Piece] {
        (0..<160).map { i in
            let fromLeft = i.isMultiple(of: 2)
            let degrees = Double.random(in: 58...82)
            return Piece(fromLeft: fromLeft,
                         angle: degrees * .pi / 180,
                         speed: Double.random(in: 620...1020),
                         delay: Double.random(in: 0...0.35),
                         spin: Double.random(in: -7...7),
                         flip: Double.random(in: 6...13),
                         size: Bool.random() ? CGSize(width: 9, height: 5) : CGSize(width: 6, height: 6),
                         round: Double.random(in: 0...1) < 0.25,
                         color: palette.randomElement()!)
        }
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let elapsed = timeline.date.timeIntervalSince(start)
                // Paper confetti is all air resistance: it shoots up, stops quickly, then
                // floats down at a slow terminal speed. Linear drag (k) on both axes gives that.
                let k = 1.45, terminal = 165.0
                for piece in pieces {
                    let t = elapsed - piece.delay
                    guard t > 0 else { continue }
                    let decay = (1 - exp(-k * t)) / k
                    let vx = cos(piece.angle) * piece.speed * (piece.fromLeft ? 1 : -1)
                    let vy = sin(piece.angle) * piece.speed
                    let x = (piece.fromLeft ? 0 : size.width) + vx * decay
                    let y = size.height - vy * decay + terminal * (t - decay)
                    guard y < size.height + 20 else { continue }
                    let fade = min(1, max(0, (Self.duration - 0.2 - elapsed) / 0.7))

                    var ctx = context
                    ctx.translateBy(x: x + sin(t * 3 + piece.spin) * 6, y: y)
                    ctx.rotate(by: .radians(piece.spin * t))
                    ctx.scaleBy(x: 1, y: max(0.15, abs(cos(t * piece.flip))))
                    let rect = CGRect(x: -piece.size.width / 2, y: -piece.size.height / 2,
                                      width: piece.size.width, height: piece.size.height)
                    let shape = piece.round ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 1.2)
                    ctx.fill(shape, with: .color(piece.color.opacity(fade)))
                }
            }
        }
    }
}

/// Warns about other window managers that would fight Louver, with a one-click Quit.
private struct ConflictNotice: View {
    @ObservedObject var conflicts: ConflictDetector

    var body: some View {
        if let first = conflicts.conflicts.first {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                Text(conflicts.conflicts.count == 1 ? "Also arranging windows: \(first.name)"
                                                    : "Also arranging windows: \(first.name) and \(conflicts.conflicts.count - 1) more")
                    .font(.callout)
                Spacer()
                Button(first.kind == .systemTiling ? "Turn Off" : "Quit") { conflicts.resolve(first) }
                    .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: 480)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.12)))
        }
    }
}

// MARK: - Background

/// Soft glow in the brand colours behind the welcome content.
private struct OnboardingBackground: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(colors: [Color(red: 0.36, green: 0.78, blue: 1.0).opacity(0.16), .clear],
                           center: UnitPoint(x: 0.2, y: 0.0), startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color(red: 0.12, green: 0.40, blue: 0.96).opacity(0.12), .clear],
                           center: UnitPoint(x: 0.9, y: 0.25), startRadius: 0, endRadius: 380)
        }
        .ignoresSafeArea()
    }
}

/// Hosts the onboarding view in a borderless-looking window. A fresh window (and so fresh
/// state) is made every time it opens: a closed SwiftUI window keeps its old state otherwise.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let permissions: PermissionsManager
    var conflicts: ConflictDetector?

    init(permissions: PermissionsManager) {
        self.permissions = permissions
    }

    /// Opens the window on the page that matters now; `fromStart` replays the whole tour.
    func show(fromStart: Bool = false) {
        // An open window is left alone, unless the whole tour is asked for.
        if let window, window.isVisible, !fromStart {
            // Called back from wherever it was left: to the middle of the screen again.
            if !(window.isKeyWindow && NSApp.isActive) { window.centerOnActiveScreen() }
            NSApp.bringToFront(window)
            return
        }
        let old = window
        window = nil
        old?.close()

        let step = fromStart ? OnboardingView.Step.welcome : startStep()
        let view = OnboardingView(permissions: permissions, conflicts: conflicts, initialStep: step.rawValue,
                                  onDone: { [weak self] in self?.close() })
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Welcome to Louver"
        // No visible title bar: the content runs edge to edge, like Apple's welcome windows.
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        AppSwitcher.practiceWindow = window
        self.window = window
        window.centerOnActiveScreen()
        NSApp.bringToFront(window)
    }

    /// First run starts at the welcome page. Someone who has been through it goes straight to
    /// whatever still needs doing.
    private func startStep() -> OnboardingView.Step {
        guard UserDefaults.standard.bool(forKey: "welcomeCompleted") else { return .welcome }
        if !permissions.isTrusted { return .permission }
        return .welcome
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        AppSwitcher.practiceMode = false
        if (notification.object as? NSWindow) === window { window = nil }
    }
}

extension NSWindow {
    /// Centres the window exactly in the usable area of the screen the pointer is on.
    /// (NSWindow.center() deliberately places windows a little above centre.)
    func centerOnActiveScreen() {
        // SwiftUI content may not have sized the window yet; do it now so we centre the real size.
        if let view = contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            let fitting = view.fittingSize
            if fitting.width > 0, fitting.height > 0 { setContentSize(fitting) }
        }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        setFrameOrigin(NSPoint(x: (area.midX - frame.width / 2).rounded(), y: (area.midY - frame.height / 2).rounded()))
    }
}

extension NSApplication {
    /// Brings Louver forward so its windows can take keyboard focus (with or without its Dock icon).
    ///
    /// On macOS 14 and later a plain activate() is only a request, and for an app with no Dock
    /// icon it is routinely refused: the window opens behind whatever was in front. So ask
    /// every way there is. Setting AXFrontmost on ourselves through Accessibility is the one
    /// the system doesn't second-guess (it's how Louver brings other apps forward too); the
    /// older ignoringOtherApps call still works where it's honoured.
    func activateCompat() {
        if AXIsProcessTrusted() {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier),
                                         kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        activate(ignoringOtherApps: true)
    }

    /// Shows one of our windows on top and focused. On macOS 14+ activation is cooperative
    /// and an accessory (no-Dock-icon) app can be refused, which would leave the window
    /// behind others. orderFrontRegardless puts it on top even then; a follow-up on the next
    /// run-loop turn makes it key once activation has gone through.
    func bringToFront(_ window: NSWindow) {
        activateCompat()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        // Activation lands a moment later. Check again shortly after, and once more a little
        // later, in case the app that was in front took it straight back.
        for delay in [0.0, 0.15, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard window.isVisible, !(self.isActive && window.isKeyWindow) else { return }
                self.activateCompat()
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
        }
    }
}
