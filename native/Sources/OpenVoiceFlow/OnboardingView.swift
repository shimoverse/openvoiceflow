import SwiftUI

/// The palette onboarding draws from — the phase-06 light/dark pairs (T2).
///
/// Onboarding used to force `.preferredColorScheme(.dark)` and hardcode hex
/// literals inline, so a Mac in light mode got a dark window that matched
/// nothing else on screen. Every role below resolves from the system scheme,
/// exactly like `DashboardView` already does, and every value is an existing
/// `DT` token or a spec'd tertiary/label pair.
struct OBPalette {
    let ground: Color
    let card: Color
    let hairline: Color
    let ink: Color
    let ink2: Color
    let ink3: Color
    let accent: Color
    /// Label on top of an accent fill — near-black on dark, white on light.
    let onAccent: Color

    static func resolve(_ scheme: ColorScheme) -> OBPalette {
        scheme == .dark
            ? OBPalette(
                ground: DT.winDark,
                card: .white.opacity(0.04),
                hairline: .white.opacity(0.07),
                ink: DT.inkDark,
                ink2: DT.ink2Dark,
                ink3: DT.ink2Dark,
                accent: DT.emberDark,
                onAccent: Color(hex: 0x1A1508))
            : OBPalette(
                ground: DT.winLight,
                card: .black.opacity(0.035),
                hairline: .black.opacity(0.07),
                ink: DT.inkLight,
                ink2: DT.ink2Light,
                ink3: DT.ink2Light,
                accent: DT.emberLight,
                onAccent: .white)
    }
}

/// One presentation decision owns both the visible payoff and its spoken announcement.
struct FirstWordsPayoff {
    let title: String
    let text: String
    let announcement: String

    init(recognizedText: String?, skipped: Bool, comparison: String?) {
        guard !skipped, let recognizedText,
              !recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            title = "READY WHEN YOU ARE"
            text = "Try your first dictation whenever you're ready."
            announcement = text
            return
        }
        title = "YOUR FIRST WORDS"
        text = "“\(recognizedText)”"
        announcement = "Your first words: \(recognizedText)" +
            (comparison.map { ". \($0)" } ?? "")
    }
}

private enum SetupPhase {
    case checking, choose, preparing, failed, ready
}

/// First-run onboarding — phase-06 redesign.
///
/// Five steps, one idea each: welcome ("I live up there") → three permissions
/// granted in sequence → speech engine and name → say anything → the payoff.
/// An eligible first launch prepares Parakeet across the first three screens;
/// failure details expose the actual error rather than guessing its cause.
struct OnboardingView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var parakeet: OnboardingParakeet
    let showDashboard: () -> Void
    @State private var step = 0
    @State private var granted: [Permission: Bool] = [:]
    @State private var setupPhase = SetupPhase.checking
    @State private var helloDone = false
    @State private var skippedFirstTake = false
    /// Polls TCC while the permissions step is on screen (see T4).
    @State private var permissionWatch: Task<Void, Never>?
    /// The menu-bar glyph waves once per run (T7).
    @State private var helloWaved = false
    /// "Up there" got no anchor: the wave plays on an icon nobody is looking
    /// at, and a crowded menu bar may not even be showing it. True when the
    /// live callout couldn't attach and the card must illustrate instead.
    @State private var showMockBar = false
    /// How many words of the ink fill have been inked in (T9).
    @State private var revealedWords = 0
    @State private var fillTask: Task<Void, Never>?
    /// Mirrors the progress card in the fixed footer, even when scrolled.
    @State private var downloadFraction: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var p: OBPalette { OBPalette.resolve(scheme) }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 44)
                .padding(.top, step == 2 ? 12 : 24)
            footer
        }
        .frame(width: 720, height: 470)
        .background(p.ground)
        .onAppear {
            if step == 0 { parakeet.startIfEligible(controller) }
            controller.recordDiscovery(.onboardingStarted)
        }
        .onChange(of: controller.settings.whisperModel) { _, model in
            if model != LocalModel.parakeet.id { parakeet.cancel() }
        }
        .onReceive(controller.modelPreparation.$target) { target in
            if target != nil { parakeet.cancel() }
        }
        .onChange(of: step) { _, newStep in
            switch newStep {
            case 1: controller.recordDiscovery(.onboardingPermissions)
            case 2: controller.recordDiscovery(.onboardingModel)
            case 3: controller.recordDiscovery(.onboardingFirstDictation)
            case 4: controller.recordDiscovery(.onboardingPayoff)
            default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSWindow.didBecomeKeyNotification)) { _ in refreshGrants() }
    }

    // MARK: chrome

    // The 4-dot pagination header is deliberately gone: it is a web carousel
    // pattern. Mac onboarding names its steps or shows nothing.

    private var footer: some View {
        HStack {
            if step > 0 && step < 4 {
                Button("‹ Back") { step -= 1 }
                    .buttonStyle(.plain).foregroundStyle(p.ink2)
            } else if !parakeet.active {
                Text("Takes about a minute.")
                    .font(.system(size: 12.5)).foregroundStyle(p.ink3)
            }
            Spacer()
            if step <= 2 && parakeet.active {
                parakeetStatus
                Spacer()
            } else if step == 2 && parakeet.state == .failed && setupPhase == .choose {
                Text("Parakeet couldn’t finish. Try again or choose another model.")
                    .font(.caption).foregroundStyle(p.ink2)
                Spacer()
            }
            primaryButton
        }
        .padding(20)
    }

    private var parakeetStatus: some View {
        HStack(spacing: 10) {
            switch parakeet.state {
            case .downloading(let percent):
                Text("Downloading Parakeet · \(LocalModel.parakeet.size) · \(percent)%")
                    .monospacedDigit()
            case .loading:
                Text("Preparing Parakeet…")
            case .ready:
                Text("Parakeet ready")
            case .idle, .failed:
                EmptyView()
            }
            if parakeet.preparing {
                Button("Cancel") { parakeet.cancel() }
                    .buttonStyle(.plain).foregroundStyle(p.accent)
            }
        }
        .font(.system(size: 12.5)).foregroundStyle(p.ink2)
    }

    @ViewBuilder private var primaryButton: some View {
        switch step {
        case 0:
            pill("Let's go") { step = 1 }
        case 1:
            // No Continue until all three are granted — before that, quiet
            // progress rather than a button that would skip setup.
            if allGranted {
                pill("Continue") { step = 2 }
            } else {
                quiet("\(grantedCount) of 3")
            }
        case 2:
            if parakeet.active {
                if !parakeet.confirmed {
                    pill("Use Parakeet") { parakeet.confirm() }
                } else if parakeet.state == .ready {
                    pill("Try it") {
                        Task { if await parakeet.use(controller), step == 2 { step = 3 } }
                    }
                } else {
                    quiet("Preparing…")
                }
            } else {
                switch setupPhase {
                case .checking:
                    quiet("Checking model…")
                case .choose:
                    pill("Download & use") { setupPhase = .preparing }
                case .preparing:
                    fillingPill("Preparing…", fraction: downloadFraction)
                case .failed:
                    pill("Try again") { setupPhase = .preparing }
                case .ready:
                    pill("Try it") { step = 3 }
                }
            }
        case 3:
            // No pill here at all: the only way forward is to speak (or Skip).
            EmptyView()
        default:
            pill("Start using it", disabled: !helloDone) {
                controller.settings.didOnboard = true
                controller.settings.save()
                controller.usageCounters.record(.onboardingCompleted)
                _ = controller.startListening()
                LoginItem.apply(controller.settings.launchAtLogin)
                NSApplication.shared.keyWindow?.close()
                // Land somewhere, not nowhere: a menu-bar app whose onboarding
                // just closed leaves a desktop with no visible change. The
                // dashboard is the room they were just promised.
                showDashboard()
            }
        }
    }

    /// Primary pill: 13.5 pt semibold, padding 22 × 10, capsule.
    private func pill(_ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(disabled ? p.ink3 : p.onAccent)
                .padding(.horizontal, 22).padding(.vertical, 10)
                .background(Capsule().fill(disabled ? p.card : p.accent))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    /// Quiet progress text where a pill would be premature.
    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(p.ink3)
            .padding(.horizontal, 22).padding(.vertical, 10)
    }

    /// Fill the disabled footer action while preparing the speech model.
    private func fillingPill(_ title: String, fraction: Double) -> some View {
        Text(title)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(p.ink3)
            .padding(.horizontal, 22).padding(.vertical, 10)
            .background(
                Capsule().fill(p.card)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule().fill(p.accent.opacity(0.3))
                                .frame(width: geo.size.width * max(0, min(1, fraction)))
                        }
                    }
                    .clipShape(Capsule())
            )
            .overlay(Capsule().strokeBorder(p.hairline))
            .animation(DT.spineCurve, value: fraction)
    }

    // MARK: steps

    @ViewBuilder private var content: some View {
        switch step {
        case 0: welcome
        case 1: permissions
        case 2:
            ScrollView {
                KnowMeDownloadStep(controller: controller, parakeet: parakeet, phase: $setupPhase,
                                   fraction: $downloadFraction, palette: p)
            }
        case 3: tryItStep
        default: payoffStep
        }
    }

    /// Step 0 — answers "where did it go?" before the user can ask it. The
    /// menu-bar glyph plays its `hello` swell while this is on screen (T7), so
    /// the sentence has something to point at.
    private var welcome: some View {
        VStack(spacing: 0) {
            Spacer()
            RingGlyph(size: 96)
            Text("I live up there.")
                .font(.system(size: 34, weight: .bold)).kerning(-1.02)  // −0.03em
                .foregroundStyle(p.ink)
                .padding(.top, 22)
            Text("No window to keep open. Just a small waveform in the menu bar, "
                 + "and a key you hold when you want to talk.")
                .font(.system(size: 14.5))
                .lineSpacing(6.5)  // line-height 1.65
                .foregroundStyle(p.ink2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .padding(.top, 12)
            if showMockBar { mockMenuBar.padding(.top, 22) }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            // Once per run, not once per visit — going Back shouldn't replay it.
            if !helloWaved {
                helloWaved = true
                NotificationCenter.default.post(name: .ovfPlayHello, object: nil)
            }
            // "Up there" points somewhere real: a callout under the live icon.
            // When the icon can't be located (crowded bar, notch), the card
            // illustrates the spot instead — re-tried on every visit, since
            // menu-bar space can free up between them.
            showMockBar = !HelloCallout.show()
        }
        .onDisappear { HelloCallout.dismiss() }
    }

    /// Fallback anchor: a pretend slice of menu bar with our waveform where
    /// it will actually sit — right side, near the clock.
    private var mockMenuBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                Spacer()
                Image(systemName: "wifi")
                Image(systemName: "battery.75")
                Image(nsImage: StatusIconRenderer.image(for: .idle))
                    .renderingMode(.template)
                    .foregroundStyle(p.accent)
                    .padding(5)
                    .background(Circle().fill(p.accent.opacity(0.16)))
                    .overlay(Circle().strokeBorder(p.accent.opacity(0.45), lineWidth: 1))
                Text("9:41")
            }
            .font(.system(size: 12))
            .foregroundStyle(p.ink2)
            .padding(.horizontal, 12)
            .frame(width: 320, height: 34)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.hairline))
            Text("Top right of your screen, near the clock.")
                .font(.system(size: 12)).foregroundStyle(p.ink3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The waveform icon sits at the top right of your screen, near the clock.")
    }

    /// Step 1 — three permissions, asked one at a time.
    ///
    /// Presenting all three Allow buttons at once gave no order and no sense of
    /// progress. Now the next row's button appears only once the previous grant
    /// lands, each row states what the permission *cannot* do, and the recovery
    /// hint is visible from the start rather than after a failure.
    private var permissions: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Allow access for dictation")
                .font(.system(size: 25, weight: .bold)).kerning(-0.625)  // −0.025em
                .foregroundStyle(p.ink)
            Text("You can change these permissions in System Settings.")
                .font(.system(size: 13)).foregroundStyle(p.ink2)
                .padding(.top, 6)

            VStack(spacing: 0) {
                ForEach(Array(Permission.onboardingOrder.enumerated()), id: \.element) { i, permission in
                    if i > 0 { divider }
                    permissionRow(permission, reachable: isReachable(i))
                }
            }
            .background(RoundedRectangle(cornerRadius: DT.rCard).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: DT.rCard).strokeBorder(p.hairline))
            .padding(.top, 18)

            if !allGranted { escapeHatch.padding(.top, 15) }
            Spacer()
        }
        .onAppear(perform: startWatchingPermissions)
        .onDisappear { permissionWatch?.cancel(); permissionWatch = nil }
    }

    /// Row 0 is always askable; row N unlocks when row N−1 is granted.
    private func isReachable(_ index: Int) -> Bool {
        guard index > 0 else { return true }
        return granted[Permission.onboardingOrder[index - 1]] ?? false
    }

    private var grantedCount: Int {
        Permission.onboardingOrder.filter { granted[$0] ?? false }.count
    }

    private var allGranted: Bool { grantedCount == Permission.onboardingOrder.count }

    private var divider: some View {
        Rectangle().fill(p.hairline).frame(height: 1).padding(.horizontal, 17)
    }

    private func permissionRow(_ permission: Permission, reachable: Bool) -> some View {
        let isGranted = granted[permission] ?? false
        // Not yet reachable: name and reason at full opacity so the user can see
        // what's coming, but no button and no limit line — they aren't being
        // asked yet.
        let showsDetail = isGranted || reachable
        return HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(isGranted ? DT.moss : p.ink.opacity(0.16))
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(permission.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.ink)
                    Text(permission.why)
                        .font(.system(size: 12.5)).foregroundStyle(p.ink2)
                }
                if showsDetail {
                    Text(permission.limit)
                        .font(.system(size: 12)).foregroundStyle(p.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if isGranted {
                Text("Allowed")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(scheme == .dark ? DT.moss : DT.mossLight)
            } else if reachable {
                Button("Allow") {
                    permission.request()
                    refreshGrants()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(p.onAccent)
                .padding(.horizontal, 17).padding(.vertical, 7)
                .background(Capsule().fill(p.accent))
            }
        }
        .padding(.horizontal, 17).padding(.vertical, 15)
        .animation(DT.arrive, value: showsDetail)
    }

    /// Help with the first outstanding permission before the user gets stuck.
    private var escapeHatch: some View {
        let target = Permission.onboardingOrder.first { !(granted[$0] ?? false) }
            ?? Permission.onboardingOrder[0]
        return HStack(spacing: 5) {
            Text("Clicked Allow and nothing happened?")
                .foregroundStyle(p.ink3)
            Button("Open System Settings") { NSWorkspace.shared.open(target.settingsURL) }
                .buttonStyle(.plain)
                .fontWeight(.semibold)
                .foregroundStyle(p.accent)
            Text("— click + and pick OpenVoiceFlow from Applications.")
                .foregroundStyle(p.ink3)
        }
        .font(.system(size: 11.5))
    }

    private func startWatchingPermissions() {
        refreshGrants()
        guard permissionWatch == nil, !allGranted else { return }
        permissionWatch = Permission.watch { statuses in
            for (permission, status) in statuses {
                granted[permission] = status == .granted
            }
            if allGranted {
                permissionWatch?.cancel()
                permissionWatch = nil
            }
        }
    }

    private func refreshGrants() {
        for permission in Permission.allCases {
            granted[permission] = permission.status == .granted
        }
    }

    // MARK: say anything → the payoff

    /// Step 3 — the moment the app stops being a promise.
    ///
    /// Whisper and Parakeet can show partial results. Other engines show the final words
    /// when the user releases the shortcut.
    private var tryItStep: some View {
        let preview = LocalModel(rawValue: controller.settings.whisperModel)?.showsLivePreview ?? true
        return VStack(alignment: .leading, spacing: 0) {
            Text("Say anything.")
                .font(.system(size: 25, weight: .bold)).kerning(-0.625)
                .foregroundStyle(p.ink)
            (Text("Hold ")
                + Text(controller.settings.hotkey.displayName).bold()
                + Text(preview ? " and talk. Not sure what to say? Read the grey line."
                               : " and talk. Release the key to see your words."))
                .font(.system(size: 13)).foregroundStyle(p.ink2)
                .padding(.top, 6)

            // macOS gives fn/🌐 its own job (emoji picker / input switch) unless
            // it's set to do nothing, which would otherwise fire on every take.
            if controller.settings.hotkey == .fn {
                HStack(spacing: 8) {
                    Text("Tip: set System Settings ▸ Keyboard ▸ \"Press 🌐 to\" → \"Do Nothing\" so the key is all yours.")
                        .font(.system(size: 11.5)).foregroundStyle(p.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open") {
                        NSWorkspace.shared.open(
                            URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(p.accent)
                }
                .padding(.top, 10)
            }

            InkFillView(
                suggestion: Self.suggestion,
                spoken: spokenText,
                revealedWords: revealedWords,
                idleHint: controller.isRecording
                    ? nil
                    : controller.isWorking ? "Transcribing on your Mac…"
                    : "Hold \(controller.settings.hotkey.glyph) and read the grey line out loud.",
                isRecording: controller.isRecording,
                palette: p)
                .padding(.top, 18)

            if !controller.isListening {
                Button("Can’t start dictation. Review permissions") { step = 1 }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(p.accent)
                    .padding(.top, 10)
            }
            if !helloDone {
                Button("Skip") {
                    fillTask?.cancel()
                    skippedFirstTake = true
                    helloDone = true
                    step = 4
                }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5)).foregroundStyle(p.ink3)
                    .padding(.top, 14)
            }
            Spacer()
        }
        .onAppear {
            controller.streamPartials = true
            _ = controller.startListening()
        }
        .onDisappear { controller.streamPartials = false }
        // Live partials reveal as they arrive; the final transcript completes
        // the fill and moves on to the payoff.
        .onChange(of: controller.partialTranscript) { _ in revealFromPartial() }
        .onChange(of: controller.lastRecognizedText) { text in
            guard text?.isEmpty == false else { return }
            helloDone = true
            completeFill()
        }
    }

    /// The grey line. Deliberately a plain sentence someone would actually say —
    /// it has to be readable aloud at a glance.
    static let suggestion = "This is much faster than typing."

    /// What the user has actually said so far: the live partial while holding,
    /// the final transcript once it lands.
    private var spokenText: String {
        controller.lastRecognizedText ?? controller.partialTranscript ?? ""
    }

    /// Reveal on a 300 ms beat while the key is held — one word per partial that
    /// brings a new word, so the fill tracks speech rather than jumping.
    private func revealFromPartial() {
        let count = spokenText.split(whereSeparator: \.isWhitespace).count
        guard count > revealedWords else { return }
        withAnimation(reduceMotion ? nil : DT.arrive) { revealedWords = count }
    }

    /// On release the remainder completes at 70 ms per word — fast, but still a
    /// fill rather than a cut, so the eye can follow it. Reduce Motion inks the
    /// whole line at once instead.
    private func completeFill() {
        let total = spokenText.split(whereSeparator: \.isWhitespace).count
        guard total > 0 else { return }
        if reduceMotion {
            revealedWords = total
            advanceToPayoff()
            return
        }
        fillTask?.cancel()
        fillTask = Task {
            while revealedWords < total, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(70))
                if Task.isCancelled { return }
                revealedWords += 1
            }
            try? await Task.sleep(for: .milliseconds(420))
            if !Task.isCancelled { advanceToPayoff() }
        }
    }

    private func advanceToPayoff() {
        guard step == 3 else { return }
        withAnimation(reduceMotion ? .linear(duration: 0.2) : DT.settle) { step = 4 }
    }

    /// Step 4 — the payoff. Everything else falls away; what's left is the
    /// user's own sentence and the one number that matters.
    private var payoffStep: some View {
        VStack(spacing: 0) {
            Spacer()
            RingGlyph(size: 76)
                .padding(.bottom, 22)
            Text(payoff.title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .kerning(0.77)
                .foregroundStyle(scheme == .dark ? DT.moss : DT.mossLight)
                .accessibilityAddTraits(.isHeader)
            Text(payoff.text)
                .font(.system(size: 21, weight: .medium))
                .lineSpacing(10.5)
                .foregroundStyle(p.ink)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .padding(.top, 14)
            if let comparison = spokenComparison {
                Text(comparison)
                    .font(.system(size: 13)).foregroundStyle(p.ink2)
                    .padding(.top, 16)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            // The most important instant in the app shouldn't be silent.
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: payoff.announcement,
                                            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// "You spoke for 4 seconds. Typing that would have taken 18." — the same
    /// 40 wpm divisor the dashboard uses, so the two never disagree.
    private var spokenComparison: String? {
        guard !skippedFirstTake, let text = controller.lastRecognizedText,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let words = text.split(whereSeparator: \.isWhitespace).count
        let spoke = max(1, Int(speechSeconds.rounded()))
        let typed = max(1, Int((Double(words) / 40.0 * 60).rounded()))
        guard typed > spoke else { return nil }
        return "You spoke for \(spoke.grouped) seconds. Typing that would have taken \(typed.grouped)."
    }

    private var speechSeconds: Double { controller.lastSpeechSeconds }

    private var payoff: FirstWordsPayoff {
        FirstWordsPayoff(recognizedText: controller.lastRecognizedText,
                         skipped: skippedFirstTake, comparison: spokenComparison)
    }
}

/// Turns raw byte callbacks into the three numbers that make waiting bearable:
/// size, rate, and a time remaining that doesn't jitter.
///
/// Rate comes from a rolling 3-second window rather than the whole transfer, so
/// it reflects the connection now instead of an average that never recovers from
/// a slow start. The ETA string is held for at least a second — recomputing it
/// on every callback makes it flicker between values and reads as broken.
@MainActor
final class DownloadMeter: ObservableObject {
    @Published private(set) var received: Int64 = 0
    @Published private(set) var expected: Int64 = 0
    @Published private(set) var rateText = ""
    @Published private(set) var etaText = ""
    /// True between the transfer finishing and the model actually being ready:
    /// WhisperKit compiles/specializes the model for this chip after the
    /// download, minutes on a first run of a large model, with no progress
    /// signal. The first cold-run test showed the result — a bar parked at
    /// 100% with no way forward. The bar now saves its last stretch for this
    /// phase and only touches 100% when the step is genuinely done.
    @Published private(set) var optimizing = false
    /// The slow crawl through the optimizing stretch — real motion, honestly
    /// labeled, never reaching the end on its own.
    @Published private(set) var creep: Double = 0
    private var creepTask: Task<Void, Never>?
    private var finished = false

    private var samples: [(t: Date, bytes: Int64)] = []
    private var lastETAUpdate = Date.distantPast

    var fraction: Double {
        guard expected > 0 else { return 0 }
        return min(1, max(0, Double(received) / Double(expected)))
    }

    /// What the bar draws: the transfer owns 0–90%, the optimize phase creeps
    /// through the 90s, and 100% is reserved for actually being done.
    var displayFraction: Double {
        if finished { return 1 }
        if optimizing { return 0.9 + creep }
        return fraction * 0.9
    }

    /// WhisperKit's progress callback reports Foundation Progress unit counts:
    /// bytes for a single-file transfer, but abstract units for multi-file
    /// model downloads. The first real cold-run showed "0 of 0 MB · 0.0 MB/s"
    /// over a half-full bar — the fraction was always right, the byte
    /// assumption never was. Every model is >10 MB, so a smaller total is
    /// unit-count, not bytes: show nothing invented in that case.
    var unitsAreBytes: Bool { expected >= 10_000_000 }

    /// "412 of 981 MB" when units are bytes; the honest percent otherwise.
    var sizeText: String {
        guard expected > 0 else { return "" }
        guard unitsAreBytes else { return percentText }
        let mb = 1_000_000.0
        return "\(Int(Double(received) / mb)) of \(Int(Double(expected) / mb)) MB"
    }

    var percentText: String {
        if finished { return "100%" }
        if optimizing { return "optimizing…" }
        return "\(Int((displayFraction * 100).rounded()))%"
    }

    /// Back to zero for a fresh transfer — switching speech engines mid-step
    /// must not inherit the previous download's bar, rate, or ETA.
    func reset() {
        creepTask?.cancel()
        creepTask = nil
        received = 0
        expected = 0
        rateText = ""
        etaText = ""
        optimizing = false
        creep = 0
        finished = false
        samples = []
        lastETAUpdate = .distantPast
    }

    /// The transfer is done but the model isn't loaded yet. Hold the bar in
    /// the reserved stretch and keep it moving — asymptotically, so it can
    /// never arrive on its own no matter how long the compile takes.
    func beginOptimizing() {
        guard !finished, !optimizing else { return }
        optimizing = true
        rateText = ""
        etaText = ""
        creepTask?.cancel()
        creepTask = Task { [weak self] in
            // 90% → ~99.5%, each step covering a shrinking slice of what's left.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled, self.optimizing else { return }
                self.creep += (0.095 - self.creep) * 0.06
            }
        }
    }

    /// Land the bar exactly on full when the load finishes, rather than leaving
    /// it wherever the last progress callback happened to fire.
    func complete() {
        creepTask?.cancel()
        creepTask = nil
        optimizing = false
        finished = true
        if expected > 0 { received = expected } else { expected = 1; received = 1 }
        etaText = ""
        rateText = ""
    }

    func update(received: Int64, expected: Int64, now: Date = Date()) {
        self.received = received
        if expected > 0 { self.expected = expected }

        samples.append((now, received))
        samples.removeAll { now.timeIntervalSince($0.t) > 3 }
        guard let first = samples.first, samples.count > 1 else { return }
        let seconds = now.timeIntervalSince(first.t)
        guard seconds > 0.25 else { return }

        let perSecond = Double(received - first.bytes) / seconds
        // A rate can only be shown when the units really are bytes; the ETA
        // below stays honest either way because it's a ratio of like units.
        rateText = (unitsAreBytes && perSecond > 0) ? String(format: "%.1f MB/s", perSecond / 1_000_000) : ""

        guard now.timeIntervalSince(lastETAUpdate) >= 1 else { return }
        lastETAUpdate = now
        guard perSecond > 0, self.expected > received else { etaText = ""; return }
        let remaining = Double(self.expected - received) / perSecond
        etaText = remaining >= 90
            ? "\(Int((remaining / 60).rounded())) min left"
            : "\(max(1, Int(remaining.rounded()))) sec left"
    }
}

/// Use the same names as Speech settings. Resolve them once, even while
/// progress updates redraw the picker.
@MainActor
private struct EngineLanguageInfo {
    let languages: [(String, String)]
    let countLabel: String
    let tooltip: String
    let supportsHinglish: Bool

    private static let catalog = Dictionary(uniqueKeysWithValues: LocalModel.allCases.map { model in
        let detail = "\(model.name) · \(model.size)\n\(model.guidance)"
        return (model.id, EngineLanguageInfo(id: model.id, guidance: detail))
    })

    static func info(for id: String) -> Self? {
        // An interrupted setup may have an older, English-only Whisper model.
        if id.hasSuffix(".en") { return Self(id: id, guidance: "English only.") }
        return catalog[id]
    }

    private init(id: String, guidance: String) {
        let list = DashboardView.supportedLanguages(for: id)
        languages = list
        supportsHinglish = LocalModel.allowsMixed(id)
        countLabel = list.count == 1 ? "1 language" : "\(list.count) languages"
        let names = list.map(\.1).sorted().joined(separator: ", ")
        tooltip = "\(guidance)\n\n\(countLabel)\n\(names)"
    }

    func matching(_ query: String) -> [(String, String)] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return languages }
        if supportsHinglish && term.caseInsensitiveCompare("Hinglish") == .orderedSame {
            return languages.filter { $0.0 == "hi" || $0.0 == "en" }
        }
        return languages.filter { $0.1.localizedStandardContains(term) }
    }
}

/// Keep lookup separate from choosing a model, which could cancel an active download.
private struct EngineLanguagesButton: View {
    let name: String
    let info: EngineLanguageInfo
    let accent: Color
    @State private var showing = false
    @State private var query = ""

    var body: some View {
        Button {
            query = ""
            showing = true
        } label: {
            HStack(spacing: 4) {
                Text(info.countLabel)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.system(size: 12))
            .foregroundStyle(accent)
            .frame(width: 98, height: 30, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Check \(info.countLabel) for \(name)")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(name) · \(info.countLabel)").font(.headline)
                if info.languages.count > 1 {
                    TextField("Find a language", text: $query)
                }
                if info.supportsHinglish {
                    Text("For Hinglish, turn on “English + Hindi on this Mac” in Settings.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                let matches = info.matching(query)
                ScrollView {
                    if matches.isEmpty {
                        Text("No matching languages for \(name).").foregroundStyle(.secondary)
                    } else {
                        ModelLanguageGrid(languages: matches)
                    }
                }
                .frame(height: min(220, CGFloat((info.languages.count + 2) / 3) * 24))
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(16).frame(width: 440)
        }
    }
}

/// Step 2 — the interview, with the download running underneath it.
///
/// The model download used to be a step of its own: a progress bar and nothing
/// to do. Now the longest wait in the product happens while the user does the
/// single most valuable thing for transcription quality — telling the app their
/// name and the words it will get wrong.
private struct KnowMeDownloadStep: View {
    @ObservedObject var controller: AppController
    let parakeet: OnboardingParakeet
    @Binding var phase: SetupPhase
    @Binding var fraction: Double
    let palette: OBPalette
    @StateObject private var meter = DownloadMeter()
    @State private var failureDetail: String?
    @State private var showDetail = false
    @State private var name = ""
    @State private var hydrated = false
    @State private var selected: String?
    @State private var recommended: LocalModel = .small
    @State private var generation = 0
    @State private var pending: Task<Void, Never>?

    private var p: OBPalette { palette }

    private typealias Engine = (id: String, name: String, size: String, benefit: String)
    private var engines: [Engine] {
        var options: [Engine] = [
            ("large-v3-v20240930", "Whisper Turbo", LocalModel.turbo.size, "Live previews"),
            ("medium", "Whisper Medium", LocalModel.medium.size, "For words Small misses"),
            ("small", "Whisper Small", LocalModel.small.size, "Everyday dictation"),
            ("tiny", "Whisper Tiny", LocalModel.tiny.size, "Smallest download")
        ]
        if recommended == .parakeet {
            let model = LocalModel.parakeet
            options.insert((model.id, model.name, model.size, "Fast · live previews"), at: 0)
        }
        // Resumed setup can have a model outside the first-run shortlist.
        // Keep that choice visible and never silently replace it.
        let current = controller.settings.whisperModel
        if !options.contains(where: { $0.id == current }) {
            let model = LocalModel(rawValue: current)
            options.insert((current, model?.name ?? current, model?.size ?? "", "Your current model"), at: 0)
        }
        return options
    }

    private var guidance: String {
        let help = "Hover for details. Click a language count to search."
        if recommended == .parakeet || controller.settings.whisperModel == LocalModel.parakeet.id {
            return "\(help) Choose Whisper for Hindi or Hinglish."
        }
        return help
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose a speech engine")
                .font(.system(size: 25, weight: .bold)).kerning(-0.625)
                .foregroundStyle(p.ink)
            Text(guidance)
                .font(.system(size: 13)).foregroundStyle(p.ink2)
                .padding(.top, 6)
            engineCard.padding(.top, 10)
            if phase == .preparing || phase == .failed {
                progressCard.padding(.top, 8)
            }
            interviewCard.padding(.top, 8)
        }
        .onAppear(perform: appear)
        .onDisappear {
            cancelPreparation()
            persist()
        }
        .onChange(of: controller.settings.whisperModel) { model in
            if model != selected { choose(model) }
        }
        .onChange(of: phase) { next in
            guard next == .preparing, let selected else { return }
            startDownload(selected)
        }
        .task(id: phase) {
            guard phase == .preparing else { return }
            while !Task.isCancelled {
                fraction = meter.displayFraction
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
    }

    private var engineCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(engines.enumerated()), id: \.element.id) { index, engine in
                let info = EngineLanguageInfo.info(for: engine.id)
                if index > 0 { Divider().overlay(p.hairline) }
                HStack(spacing: 12) {
                    Button {
                        if selected != engine.id {
                            parakeet.cancel()
                            choose(engine.id)
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Circle()
                                .strokeBorder(selected == engine.id ? p.accent : p.ink3, lineWidth: 1.5)
                                .background(Circle().fill(selected == engine.id ? p.accent : .clear).padding(3.5))
                                .frame(width: 15, height: 15)
                            LocalModelIcon(model: LocalModel(rawValue: engine.id), size: 20)
                            Text(engine.name)
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(p.ink)
                            if engine.id == recommended.id {
                                Text("Recommended")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(p.accent)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .fixedSize()
                            }
                            Text(engine.benefit)
                                .font(.system(size: 12)).foregroundStyle(p.ink2)
                                .lineLimit(1)
                            Spacer()
                            Text(engine.size)
                                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(p.ink3)
                                .fixedSize()
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(engine.name), \(engine.size). \(engine.benefit)")
                    .accessibilityValue(engine.id == recommended.id ? "Recommended" : "")
                    .accessibilityHint(LocalModel(rawValue: engine.id)?.guidance ?? "")
                    .accessibilityAddTraits(selected == engine.id ? .isSelected : [])
                    if let info {
                        EngineLanguagesButton(name: engine.name, info: info, accent: p.accent)
                    }
                }
                .padding(.horizontal, 16)
                .help(info?.tooltip ?? engine.benefit)
            }
        }
        .background(RoundedRectangle(cornerRadius: DT.rCard).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: DT.rCard).strokeBorder(p.hairline))
    }

    private var interviewCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            KnowMeTextField(
                label: "Your name (optional)",
                placeholder: "Alex Chen",
                text: $name,
                ink: p.ink, ink2: p.ink2,
                fill: p.ink.opacity(0.06),
                accent: p.accent)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: DT.rCard).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: DT.rCard).strokeBorder(p.hairline))
    }

    private var scheme_chipInk: Color {
        p.ink == DT.inkDark ? DT.chipInkDark : DT.chipInkLight
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Speech engine")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(scheme_chipInk)
                Spacer()
                if phase == .failed {
                    Text("stopped").font(.system(size: 11.5)).foregroundStyle(DT.errorAccent)
                } else {
                    metric(meter.sizeText, color: p.ink2)
                    if !meter.rateText.isEmpty {
                        dot; metric(meter.rateText, color: p.ink2)
                    }
                    if !meter.etaText.isEmpty {
                        dot
                        Text(meter.etaText)
                            .font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(p.accent)
                    }
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.ink.opacity(0.09))
                    Capsule().fill(phase == .failed ? DT.errorAccent : p.accent)
                        .frame(width: geo.size.width * meter.displayFraction)
                }
            }
            .frame(height: 5)
            .animation(DT.spineCurve, value: meter.displayFraction)
            .padding(.top, 11)

            if phase == .failed {
                HStack {
                    Text("Couldn’t prepare this model. Try again or choose another.")
                        .font(.system(size: 12.5)).foregroundStyle(p.ink2)
                    Button(showDetail ? "Hide details" : "Details") { showDetail.toggle() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5)).foregroundStyle(p.ink3)
                }
                .padding(.top, 7)
                if showDetail, let failureDetail {
                    Text(failureDetail)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(p.ink3)
                        .textSelection(.enabled)
                        .lineLimit(4)
                        .padding(.top, 6)
                }
            } else {
                Text(meter.optimizing
                     ? "Preparing the model for your Mac…"
                     : "Files are downloaded once. Dictation runs on your Mac.")
                    .font(.system(size: 11)).foregroundStyle(p.ink3)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 17).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: DT.rCard).fill(p.ink.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: DT.rCard).strokeBorder(p.hairline))
    }

    private func metric(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(color)
    }

    private var dot: some View {
        Text("·").font(.system(size: 11.5)).foregroundStyle(p.ink3)
    }

    private func appear() {
        // Hydrate the draft from the saved profile once, not on every entry —
        // persist() only runs when the step is left, so re-reading on every
        // visit would replace a just-typed name with the stale value on disk.
        if !hydrated {
            hydrated = true
            name = controller.profileStore.profile.name
        }
        recommended = parakeet.active ? .parakeet : OnboardingModelPolicy.recommended(
            language: controller.settings.language, mixed: controller.tools.mixed)
        choose(controller.settings.whisperModel)
    }

    private func cancelPreparation() {
        generation += 1
        pending?.cancel()
        pending = nil
        meter.reset()
        fraction = 0
        failureDetail = nil
        showDetail = false
    }

    /// Browsing the models never starts a network transfer or changes Settings.
    private func choose(_ id: String) {
        cancelPreparation()
        selected = id
        guard id == controller.settings.whisperModel else {
            phase = .choose
            return
        }
        phase = .checking
        let gen = generation
        let selection = controller.modelSelectionGeneration
        pending = Task {
            let ready = await controller.isModelReady(id, generation: selection)
            guard gen == generation, !Task.isCancelled else { return }
            phase = ready ? .ready : .choose
        }
    }

    private func startDownload(_ engine: String) {
        cancelPreparation()
        let gen = generation
        pending = Task {
            do {
                let progress: Transcriber.DownloadProgressObserver = { [self] received, expected in
                    Task { @MainActor in
                        guard gen == generation, phase == .preparing else { return }
                        meter.update(received: received, expected: expected)
                        if expected > 0 && received >= expected { meter.beginOptimizing() }
                    }
                }
                let selection: Int
                if let choice = LocalModel(rawValue: engine), choice.needsPreparation {
                    selection = try await controller.prepareOnboardingChoice(choice, progress: progress)
                } else {
                    selection = try await controller.selectModel(engine)
                    try Task.checkCancellation()
                    if !(await controller.isModelReady(engine, generation: selection)) {
                        try await controller.prepareModelForOnboarding(engine, generation: selection, progress: progress)
                    }
                }
                guard await controller.isModelReady(engine, generation: selection) else {
                    throw LocalSpeechError.failed
                }
                guard gen == generation, !Task.isCancelled else { return }
                meter.complete()
                phase = .ready
            } catch {
                // Ignore only our own cancellation. A transfer that stops on its
                // own must offer retry rather than leaving setup stuck at 99%.
                guard gen == generation, !Task.isCancelled else { return }
                failureDetail = error.localizedDescription
                meter.reset()
                phase = .failed
            }
        }
    }

    /// Answers are written when the step is left, so a user who types and moves
    /// on doesn't lose them to a missing Save button. Words-they'd-get-wrong
    /// moved out of onboarding entirely (it was one ask too many); existing
    /// terms on disk pass through untouched.
    private func persist() {
        var profile = controller.profileStore.profile
        profile.name = name.trimmingCharacters(in: .whitespaces)
        controller.profileStore.profile = profile
        controller.dictionaryStore.seed(with: controller.profileStore.dictionaryWords)
    }
}

/// The ink fill — the moment the app stops being a promise.
///
/// A suggested sentence sits in the field in grey and the user's own words ink in
/// over it, word by word, with the caret walking the boundary between spoken and
/// unspoken.
///
/// The suggestion is a *suggestion*, not a script. If the user says something
/// else, the grey line is discarded the instant their words stop matching it and
/// their own words fill the field instead — so the moment still belongs to them.
/// When the two happen to agree it reads as a clean colour fill.
private struct InkFillView: View {
    let suggestion: String
    /// What the user has actually said (live partial, then the final transcript).
    let spoken: String
    /// How many of those words have been inked in so far.
    let revealedWords: Int
    /// Shown before anything has been heard.
    let idleHint: String?
    /// The key is down right now — the card acknowledges it instantly, before
    /// the first partial can possibly arrive. Whisper needs a second or two of
    /// audio; without this the user reads that gap as "it can't hear me."
    let isRecording: Bool
    let palette: OBPalette

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Spoken / unspoken / caret, per appearance.
    private var inked: Color { scheme == .dark ? Color(hex: 0xEAE6DD) : Color(hex: 0x26221B) }
    private var unInked: Color { scheme == .dark ? Color(hex: 0x3E3A33) : Color(hex: 0xC6C0B2) }
    private var caret: Color { scheme == .dark ? Color(hex: 0xE8974E) : Color(hex: 0xB4661F) }

    private var spokenWords: [String] {
        spoken.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private var suggestionWords: [String] {
        suggestion.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The words to draw, and how many of them are inked.
    ///
    /// While the spoken words still match the suggestion word-for-word, the rest
    /// of the suggestion stays on as the grey tail. The moment they diverge the
    /// suggestion is dropped — showing a grey tail the user is not going to say
    /// would be a lie about what happens next.
    private var line: (words: [String], inkedCount: Int) {
        let said = spokenWords
        guard !said.isEmpty else { return (suggestionWords, 0) }
        let shown = min(revealedWords, said.count)
        let matches = zip(said, suggestionWords).allSatisfy { normalise($0) == normalise($1) }
        if matches && said.count <= suggestionWords.count {
            return (suggestionWords, shown)
        }
        return (said, shown)
    }

    /// Case- and punctuation-insensitive, so "typing." and "typing" agree.
    private func normalise(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }

    var body: some View {
        let content = line
        return VStack(alignment: .leading, spacing: 0) {
            // A wrapping run of words, each coloured by whether it's been said.
            // Under Reduce Motion the whole line inks at once, with no per-word
            // stagger and no caret walk.
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                wrapped(content.words, inkedCount: content.inkedCount)
                if !reduceMotion, content.inkedCount < content.words.count || content.inkedCount == 0 {
                    Rectangle().fill(caret)
                        .frame(width: 2, height: 22)
                        .padding(.leading, 3)
                }
            }
            if spokenWords.isEmpty {
                if isRecording {
                    // Instant acknowledgement, ahead of the first partial.
                    HStack(spacing: 6) {
                        Circle().fill(caret).frame(width: 6, height: 6)
                        Text("Listening — go on.")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(caret)
                    }
                    .padding(.top, 10)
                } else if let idleHint {
                    // The instruction is the point of this card — accent
                    // weight, not a footnote (the grey line alone read as
                    // decoration, and users waited for something to happen).
                    Text(idleHint)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.top, 10)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: DT.rCard).fill(palette.card))
        .overlay(RoundedRectangle(cornerRadius: DT.rCard)
            .strokeBorder(isRecording ? caret.opacity(0.55) : palette.hairline,
                          lineWidth: isRecording ? 1.5 : 1))
        .animation(.easeOut(duration: 0.15), value: isRecording)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenWords.isEmpty ? (idleHint ?? suggestion) : spoken)
    }

    /// `Text` concatenation wraps as one paragraph, which a word-per-view HStack
    /// cannot do — and per-word colouring is exactly what `Text` + `+` is for.
    private func wrapped(_ words: [String], inkedCount: Int) -> some View {
        let run = words.enumerated().reduce(Text("")) { acc, pair in
            let (i, word) = pair
            return acc + Text(i == 0 ? word : " " + word)
                .font(.system(size: 21))
                .foregroundColor(i < inkedCount ? inked : unInked)
        }
        return run
            .kerning(-0.21)      // −0.01em at 21 pt
            .lineSpacing(6.3)    // line-height 1.5
    }
}
