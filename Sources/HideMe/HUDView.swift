import AppKit
import SwiftUI

struct HUDView: View {
    @Bindable var store: TranscriptStore
    var onSearchFocusChanged: (Bool) -> Void

    @State private var showSettings = false
    @State private var showContext = false
    @State private var showSearch = false
    @State private var autoScrollTranscript = true

    @FocusState private var focusedField: FocusTarget?

    private enum FocusTarget: Hashable {
        case search
        case askInput
        case profileField
    }

    private var neonColor: Color {
        switch store.neonTheme {
        case .cyan: return Color(red: 0.14, green: 0.96, blue: 0.89)
        case .mint: return Color(red: 0.30, green: 0.98, blue: 0.55)
        case .gold: return Color(red: 1.00, green: 0.84, blue: 0.25)
        case .ice:  return Color(red: 0.45, green: 0.86, blue: 1.00)
        }
    }

    private var backdropTintOpacity: Double {
        max(0.04, 0.60 * (1.0 - store.glassTransparency))
    }

    private var blurOpacity: Double {
        max(0.12, 1.0 - store.glassTransparency * 0.84)
    }

    private var foregroundContentOpacity: Double {
        max(0.75, 1.0 - store.glassTransparency * 0.22)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if showSearch {
                searchBar
            }
            if showContext {
                contextAndAIDrawer
            }
            if showSettings {
                settingsDrawer
            }
            if let error = store.errorMessage {
                errorBanner(error)
            }
            mainContentArea
            footerBar
        }
        .background(glassBackground)
        .overlay(glassSpecularBorder)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .preferredColorScheme(.dark)
        .onChange(of: focusedField) { _, newValue in
            onSearchFocusChanged(newValue != nil)
        }
    }

    // MARK: - Glass Background & Border

    private var glassBackground: some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                .opacity(blurOpacity)

            Color.black.opacity(backdropTintOpacity)

            LinearGradient(
                colors: [
                    Color.white.opacity(0.10 * (1.0 - store.glassTransparency * 0.6)),
                    Color.clear,
                    neonColor.opacity(0.04)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var glassSpecularBorder: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.42),
                        store.isCapturing ? neonColor.opacity(0.48) : Color.white.opacity(0.14),
                        Color.white.opacity(0.22)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.1
            )
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: store.stealthStatus.isFullyStealth ? "eye.slash.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.stealthStatus.isFullyStealth ? neonColor : Color.yellow)

                Text("HideMe")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95))
            }
            .overlay(WindowDragArea())

            if store.isCapturing {
                HStack(spacing: 4) {
                    if store.captureSystemAudio {
                        LevelMeterPill(label: "", level: store.systemLevel, color: neonColor)
                    }
                    if store.captureMicrophone {
                        LevelMeterPill(label: "", level: store.micLevel, color: .purple)
                    }
                }
            }

            Spacer(minLength: 4)
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(Rectangle())
                .overlay(WindowDragArea())

            // Always-visible Glass Transparency control
            HStack(spacing: 5) {
                Image(systemName: "drop.halffull")
                    .font(.system(size: 11))
                    .foregroundStyle(neonColor.opacity(0.85))
                Slider(value: $store.glassTransparency, in: 0.0...0.92)
                    .frame(width: 78)
                    .controlSize(.mini)
                    .tint(neonColor)
                Text("\(Int(store.glassTransparency * 100))%")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 28, alignment: .trailing)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .help("Adjust glass transparency (keeps neon answer text readable)")

            Picker("Layout", selection: $store.layoutMode) {
                ForEach(HUDLayoutMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 188)
            .controlSize(.small)

            Button {
                store.answerLatestFromTranscript()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.isGeneratingAnswer ? "sparkles" : "bolt.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(store.isGeneratingAnswer ? "Thinking…" : "Answer")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(neonColor.opacity(0.24))
                        .overlay(Capsule().strokeBorder(neonColor.opacity(0.75), lineWidth: 1))
                )
                .foregroundStyle(neonColor)
            }
            .buttonStyle(.plain)
            .help("Answer latest interviewer question now (⌘⇧A)")

            Button {
                store.toggleCapture()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.isCapturing ? "stop.fill" : "waveform")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(store.isStarting ? "Starting…" : (store.isCapturing ? "Stop" : "Listen"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(store.isCapturing ? Color.red.opacity(0.78) : Color.white.opacity(0.16))
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(store.isStarting)

            IconHUDButton(systemName: "person.text.rectangle", isActive: showContext, accent: neonColor, help: "Role, FeroAI background, Master Prompt & AI provider") {
                showContext.toggle()
                if showContext { showSettings = false }
                if !showContext { focusedField = nil }
            }

            IconHUDButton(systemName: "magnifyingglass", isActive: showSearch, accent: neonColor, help: "Filter transcript") {
                showSearch.toggle()
                if !showSearch {
                    store.searchQuery = ""
                    focusedField = nil
                } else {
                    onSearchFocusChanged(true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        focusedField = .search
                    }
                }
            }

            IconHUDButton(systemName: "slider.horizontal.3", isActive: showSettings, accent: neonColor, help: "Neon color, text size, speed & audio settings") {
                showSettings.toggle()
                if showSettings { showContext = false }
            }

            IconHUDButton(systemName: store.isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", isActive: store.isExpanded, accent: neonColor, help: store.isExpanded ? "Restore window size" : "Enlarge screen") {
                store.onToggleExpandRequested?()
            }

            IconHUDButton(systemName: "eye.slash", isActive: false, accent: neonColor, help: "Hide overlay (⌘⇧H)") {
                store.onToggleVisibilityRequested?()
            }

            IconHUDButton(systemName: "xmark", isActive: false, accent: neonColor, help: "Quit HideMe") {
                store.onQuitRequested?()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.05))
    }

    // MARK: - Search

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("Filter live transcript…", text: $store.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focusedField, equals: .search)
            if !store.searchQuery.isEmpty {
                Button {
                    store.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05))
        .overlay(Divider().opacity(0.18), alignment: .bottom)
    }

    // MARK: - Interview Context & AI Setup Drawer

    private var contextAndAIDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("Provider", selection: $store.profile.provider) {
                    ForEach(AIProviderKind.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 235)
                .controlSize(.small)

                Picker("Focus", selection: $store.profile.focusMode) {
                    ForEach(InterviewFocusMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 145)
                .controlSize(.small)

                Picker("Style", selection: $store.profile.answerStyle) {
                    ForEach(AnswerLengthStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 130)
                .controlSize(.small)

                Toggle("Auto-Answer", isOn: $store.profile.autoAnswerQuestions)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Toggle("Web Search", isOn: $store.profile.webSearchEnabled)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
            }

            if store.profile.provider == .gemini {
                HStack(spacing: 8) {
                    Text("Gemini Key")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    SecureField("Paste AIza... key (stored in Keychain)", text: $store.geminiAPIKey)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .focused($focusedField, equals: .profileField)
                    Text("Model")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("gemini-2.5-flash", text: $store.profile.geminiModel)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 140)
                        .focused($focusedField, equals: .profileField)
                }
            } else if store.profile.provider == .openAICompatible {
                HStack(spacing: 8) {
                    Text("Base URL")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("https://api.openai.com/v1", text: $store.profile.openAIBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .focused($focusedField, equals: .profileField)
                    Text("Model")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("gpt-4o-mini", text: $store.profile.openAIModel)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 120)
                        .focused($focusedField, equals: .profileField)
                    SecureField("API Key (blank for Ollama)", text: $store.openAIAPIKey)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 160)
                        .focused($focusedField, equals: .profileField)
                }
            }

            HStack(spacing: 8) {
                TextField("Target Role (e.g. Product Manager)", text: $store.profile.role)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($focusedField, equals: .profileField)
                TextField("Target Company / Interview Stage", text: $store.profile.company)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($focusedField, equals: .profileField)
                Button("PM Defaults") {
                    store.resetProfileToPMDefaults()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reset to FeroAI Product Manager background & Natural Master Prompt")
            }

            TextField("Background / Projects (preloaded with FeroAI PM experience)…", text: $store.profile.resumeHighlights, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...3)
                .controlSize(.small)
                .focused($focusedField, equals: .profileField)

            TextField("Master Prompt / Speaking Style instructions…", text: $store.profile.customMasterPrompt, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...3)
                .controlSize(.small)
                .focused($focusedField, equals: .profileField)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.black.opacity(0.28))
        .overlay(Divider().opacity(0.18), alignment: .bottom)
    }

    // MARK: - Settings Drawer

    private var settingsDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Picker("Neon", selection: $store.neonTheme) {
                    ForEach(NeonTheme.allCases) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }
                .labelsHidden()
                .frame(width: 125)
                .controlSize(.small)

                HStack(spacing: 4) {
                    Text("Text")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Button("A-") { store.fontSize = max(12, store.fontSize - 1) }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    Button("A+") { store.fontSize = min(28, store.fontSize + 1) }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }

                HStack(spacing: 5) {
                    Text("Flow Speed")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Slider(value: $store.teleprompterSpeed, in: 10...75)
                        .frame(width: 90)
                        .tint(neonColor)
                }

                Spacer()

                Toggle("Ghost Click-Through (⌘⇧G)", isOn: $store.isClickThrough)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
            }

            HStack(spacing: 12) {
                Picker("Language", selection: $store.selectedLocaleID) {
                    ForEach(store.availableLocaleIDs, id: \.self) { id in
                        Text(Locale(identifier: id).localizedString(forIdentifier: id) ?? id)
                            .tag(id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 190)
                .controlSize(.small)

                Picker("Engine", selection: $store.backend) {
                    ForEach(SystemAudioBackend.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 210)
                .controlSize(.small)

                Spacer()

                Button("Verify Stealth") {
                    store.onVerifyStealthRequested?()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.24))
        .overlay(Divider().opacity(0.18), alignment: .bottom)
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(2)
            Spacer()
            if message.localizedCaseInsensitiveContains("Privacy") || message.localizedCaseInsensitiveContains("permission") {
                Button("Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            Button {
                store.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.18))
    }

    // MARK: - Main Content (Split / Transcript / Copilot)

    @ViewBuilder
    private var mainContentArea: some View {
        Group {
            switch store.layoutMode {
            case .split:
                HSplitView {
                    transcriptPane
                        .frame(minWidth: 230, idealWidth: 320, maxWidth: 460)
                    copilotPane
                        .frame(minWidth: 360, idealWidth: 740)
                }
            case .transcript:
                transcriptPane
            case .copilot:
                copilotPane
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(foregroundContentOpacity)
    }

    // MARK: - Transcript Pane

    private var transcriptPane: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        if store.filteredSegments.isEmpty && store.volatileSystemText.isEmpty && store.volatileMicText.isEmpty {
                            emptyTranscriptView
                        } else {
                            ForEach(store.filteredSegments) { segment in
                                TranscriptRow(segment: segment, fontSize: max(12, store.fontSize - 2.5), accent: neonColor) {
                                    store.answerQuestion(segment.text)
                                }
                                .id(segment.id)
                            }

                            if !store.volatileSystemText.isEmpty {
                                VolatileRow(source: .system, text: store.volatileSystemText, fontSize: max(12, store.fontSize - 2.5), accent: neonColor)
                                    .id("volatile-sys")
                            }
                            if !store.volatileMicText.isEmpty {
                                VolatileRow(source: .mic, text: store.volatileMicText, fontSize: max(12, store.fontSize - 2.5), accent: neonColor)
                                    .id("volatile-mic")
                            }
                        }
                        Color.clear
                            .frame(height: 2)
                            .id("bottom-anchor")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .textSelection(.enabled)
                .onChange(of: store.segments.count) { _, _ in
                    if autoScrollTranscript {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: store.volatileSystemText) { _, _ in
                    if autoScrollTranscript {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: store.volatileMicText) { _, _ in
                    if autoScrollTranscript {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }

                Button {
                    autoScrollTranscript.toggle()
                    if autoScrollTranscript {
                        withAnimation { proxy.scrollTo("bottom-anchor", anchor: .bottom) }
                    }
                } label: {
                    Image(systemName: autoScrollTranscript ? "arrow.down.circle.fill" : "pause.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(autoScrollTranscript ? neonColor : Color.yellow)
                        .padding(6)
                        .background(Circle().fill(Color.black.opacity(0.45)))
                }
                .buttonStyle(.plain)
                .padding(8)
                .help(autoScrollTranscript ? "Auto-scroll ON (click to pause)" : "Auto-scroll paused")
            }
        }
    }

    private var emptyTranscriptView: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: 20)
    }

    // MARK: - Uncluttered Neon Teleprompter Copilot Pane

    private var activeAnswer: CopilotAnswer? {
        guard !store.answers.isEmpty else { return nil }
        let safeIdx = min(max(0, store.selectedAnswerIndex), store.answers.count - 1)
        return store.answers[safeIdx]
    }

    private var copilotPane: some View {
        VStack(spacing: 0) {
            // Minimal Quick-Ask + Teleprompter Micro-Bar
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundStyle(neonColor)

                TextField("Ask anything or type follow-up…", text: $store.manualQuestionText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.92))
                    .focused($focusedField, equals: .askInput)
                    .onSubmit {
                        store.submitManualQuestion()
                    }

                if !store.manualQuestionText.isEmpty {
                    Button {
                        store.submitManualQuestion()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(neonColor)
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 12).opacity(0.22)

                // Teleprompter flow controls
                Button {
                    store.teleprompterFlow.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: store.teleprompterFlow ? "pause.fill" : "play.fill")
                            .font(.system(size: 9))
                        Text(store.teleprompterFlow ? "Flow" : "Paused")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(store.teleprompterFlow ? neonColor : .white.opacity(0.72))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Toggle bottom-to-top news flow")

                if store.answers.count > 1 {
                    HStack(spacing: 4) {
                        Button {
                            store.selectedAnswerIndex = min(store.answers.count - 1, store.selectedAnswerIndex + 1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.selectedAnswerIndex >= store.answers.count - 1)

                        Text("\(store.selectedAnswerIndex + 1)/\(store.answers.count)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.68))

                        Button {
                            store.selectedAnswerIndex = max(0, store.selectedAnswerIndex - 1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.selectedAnswerIndex <= 0)
                    }
                    .foregroundStyle(.white.opacity(0.8))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.04))
            .overlay(Divider().opacity(0.16), alignment: .bottom)

            // Main Uncluttered Neon Reading Viewport
            if let answer = activeAnswer {
                NewsTeleprompterView(
                    answer: answer,
                    fontSize: store.fontSize,
                    neonColor: neonColor,
                    isFlowing: store.teleprompterFlow,
                    scrollSpeed: store.teleprompterSpeed,
                    onRefine: { style in
                        store.answerQuestion(answer.question, styleOverride: style)
                    },
                    onCopy: {
                        store.copyAnswer(answer)
                    }
                )
            } else {
                emptyCopilotView
            }
        }
    }

    private var emptyCopilotView: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            Spacer()

            SourceTogglePill(title: "SYS", isOn: $store.captureSystemAudio, color: neonColor)
            SourceTogglePill(title: "MIC", isOn: $store.captureMicrophone, color: .purple)

            Divider().frame(height: 12).opacity(0.25)

            FooterActionButton(title: "Copy", systemName: "doc.on.doc") {
                store.copyAllToClipboard()
            }
            FooterActionButton(title: "Save", systemName: "square.and.arrow.down") {
                store.exportTranscript()
            }
            FooterActionButton(title: "Clear", systemName: "trash") {
                store.clearTranscript()
                store.clearAnswers()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.04))
    }
}

// MARK: - Neon News-Style Bottom-to-Top Teleprompter

private struct NewsTeleprompterView: View {
    let answer: CopilotAnswer
    let fontSize: Double
    let neonColor: Color
    let isFlowing: Bool
    let scrollSpeed: Double
    let onRefine: (AnswerLengthStyle) -> Void
    let onCopy: () -> Void

    @State private var scrollOffset: CGFloat = 0
    @State private var manualAdjustment: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var lastTickDate: Date = Date()
    @State private var isHoveringText = false
    @State private var resetToken = UUID()

    var body: some View {
        VStack(spacing: 0) {
            // Minimal refine actions
            HStack(spacing: 8) {
                Spacer(minLength: 6)

                SmallPillAction(title: "↺") {
                    resetToBottom()
                }
                .help("Restart flow from bottom")

                SmallPillAction(title: "Spoken") { onRefine(.spoken) }
                SmallPillAction(title: "Bullets") { onRefine(.concise) }
                SmallPillAction(title: "Deeper") { onRefine(.detailed) }
                SmallPillAction(title: "Copy", action: onCopy)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            // Smooth bottom-to-top scrolling neon viewport
            GeometryReader { geo in
                let viewportHeight = geo.size.height

                TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isFlowing || isHoveringText)) { timeline in
                    let _ = updateScroll(now: timeline.date, viewportHeight: viewportHeight)

                    ZStack(alignment: .topLeading) {
                        if answer.answerText.isEmpty && answer.isStreaming {
                            VStack {
                                Spacer()
                                ProgressView()
                                    .controlSize(.small)
                                Spacer()
                            }
                            .frame(maxWidth: .infinity)
                        } else {
                            let startY = max(40, viewportHeight * 0.58)
                            let effectiveY = startY - scrollOffset + manualAdjustment

                            NeonAnswerBody(text: answer.answerText, fontSize: fontSize, neonColor: neonColor)
                                .padding(.horizontal, 22)
                                .padding(.bottom, 32)
                                .frame(width: geo.size.width, alignment: .leading)
                                .background(
                                    GeometryReader { inner in
                                        Color.clear
                                            .preference(key: ContentHeightKey.self, value: inner.size.height)
                                    }
                                )
                                .offset(y: effectiveY)
                        }
                    }
                    .frame(width: geo.size.width, height: viewportHeight, alignment: .topLeading)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                manualAdjustment += value.translation.height * 0.12
                            }
                    )
                    .onHover { hovering in
                        isHoveringText = hovering
                        lastTickDate = Date()
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.10),
                                .init(color: .black, location: 0.88),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
                .onPreferenceChange(ContentHeightKey.self) { h in
                    contentHeight = h
                }
            }
            .onChange(of: answer.id) { _, _ in
                resetToBottom()
            }
            .onChange(of: resetToken) { _, _ in
                scrollOffset = 0
                manualAdjustment = 0
                lastTickDate = Date()
            }
        }
    }

    private func resetToBottom() {
        resetToken = UUID()
    }

    private func updateScroll(now: Date, viewportHeight: CGFloat) -> Bool {
        let dt = now.timeIntervalSince(lastTickDate)
        DispatchQueue.main.async {
            lastTickDate = now
            guard isFlowing, !isHoveringText, dt > 0, dt < 0.25 else { return }
            let next = scrollOffset + CGFloat(scrollSpeed * dt)
            let maxDistance = max(viewportHeight, contentHeight + viewportHeight * 0.65)
            if next > maxDistance && !answer.isStreaming {
                // Smoothly loop back from the bottom once the entire answer finishes passing through
                scrollOffset = 0
                manualAdjustment = 0
            } else {
                scrollOffset = next
            }
        }
        return true
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct NeonAnswerBody: View {
    let text: String
    let fontSize: Double
    let neonColor: Color

    var body: some View {
        let blocks = text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    if let attr = try? AttributedString(markdown: trimmed, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                        Text(attr)
                            .font(.system(size: fontSize, weight: .medium))
                            .lineSpacing(6)
                            .foregroundStyle(neonColor)
                            .shadow(color: Color.black.opacity(0.92), radius: 1.5, x: 0, y: 1)
                            .shadow(color: neonColor.opacity(0.55), radius: 7, x: 0, y: 0)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(trimmed)
                            .font(.system(size: fontSize, weight: .medium))
                            .lineSpacing(6)
                            .foregroundStyle(neonColor)
                            .shadow(color: Color.black.opacity(0.92), radius: 1.5, x: 0, y: 1)
                            .shadow(color: neonColor.opacity(0.55), radius: 7, x: 0, y: 0)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .textSelection(.enabled)
    }
}

// MARK: - Subviews

private struct TranscriptRow: View {
    let segment: TranscriptSegment
    let fontSize: Double
    let accent: Color
    let onAsk: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(segment.source.label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill((segment.source == .system ? accent : Color.purple).opacity(0.20))
                )
                .foregroundStyle(segment.source == .system ? accent : Color.purple)

            Text(segment.text)
                .font(.system(size: fontSize))
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 2)

            if isHovering {
                Button(action: onAsk) {
                    Image(systemName: "bolt.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .help("Answer this question")
            }
        }
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

private struct SmallPillAction: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

private struct VolatileRow: View {
    let source: AudioSourceKind
    let text: String
    let fontSize: Double
    let accent: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("LIVE")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(accent)

            Text(text)
                .font(.system(size: fontSize))
                .italic()
                .foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(accent.opacity(0.10))
        )
    }
}

private struct LevelMeterPill: View {
    let label: String
    let level: Float
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule()
                        .fill(color)
                        .frame(width: max(2, geo.size.width * CGFloat(level)))
                }
            }
            .frame(width: 22, height: 5)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }
}

private struct SourceTogglePill: View {
    let title: String
    @Binding var isOn: Bool
    let color: Color

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Text(title)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(
                    Capsule()
                        .fill(isOn ? color.opacity(0.22) : Color.white.opacity(0.06))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isOn ? color.opacity(0.6) : Color.white.opacity(0.14), lineWidth: 0.8)
                )
                .foregroundStyle(isOn ? color : .white.opacity(0.45))
        }
        .buttonStyle(.plain)
    }
}

private struct IconHUDButton: View {
    let systemName: String
    let isActive: Bool
    let accent: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isActive ? accent : .white.opacity(0.80))
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isActive ? accent.opacity(0.18) : Color.white.opacity(0.07))
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct FooterActionButton: View {
    let title: String
    let systemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: systemName)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.78))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }
}

private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
