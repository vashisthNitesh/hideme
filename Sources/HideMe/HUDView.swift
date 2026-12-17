import AppKit
import SwiftUI

struct HUDView: View {
    @Bindable var store: TranscriptStore
    var onSearchFocusChanged: (Bool) -> Void

    @State private var showSetup = false
    @State private var setupTab: SetupTab = .profile
    @State private var showSearch = false
    @State private var autoScrollTranscript = true

    @FocusState private var focusedField: FocusTarget?

    private enum FocusTarget: Hashable {
        case search
        case askInput
        case profileField
    }

    private enum SetupTab: String, CaseIterable, Identifiable {
        case profile = "Profile"
        case ai = "AI & Search"
        case display = "Display & Audio"
        var id: String { rawValue }
    }

    private var accentColor: Color {
        Color(red: 0.56, green: 0.83, blue: 1.0)
    }

    private var backdropTintOpacity: Double {
        max(0.04, 0.58 * (1.0 - store.glassTransparency))
    }

    private var blurOpacity: Double {
        max(0.12, 1.0 - store.glassTransparency * 0.84)
    }

    private var foregroundContentOpacity: Double {
        max(0.78, 1.0 - store.glassTransparency * 0.20)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if showSearch {
                searchBar
            }
            if showSetup {
                unifiedSetupDrawer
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
                    Color.white.opacity(0.09 * (1.0 - store.glassTransparency * 0.6)),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var glassSpecularBorder: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.38),
                        store.isCapturing ? accentColor.opacity(0.45) : Color.white.opacity(0.14),
                        Color.white.opacity(0.20)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.0
            )
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: store.stealthStatus.isFullyStealth ? "eye.slash.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.stealthStatus.isFullyStealth ? Color.green.opacity(0.9) : Color.yellow)

                Text("HideMe")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
            }
            .overlay(WindowDragArea())

            if store.isCapturing {
                HStack(spacing: 4) {
                    if store.captureSystemAudio {
                        LevelMeterPill(level: store.systemLevel, color: accentColor)
                    }
                    if store.captureMicrophone {
                        LevelMeterPill(level: store.micLevel, color: .purple)
                    }
                }
            }

            Spacer(minLength: 4)
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(Rectangle())
                .overlay(WindowDragArea())

            // Use-case mode selector
            Picker("Mode", selection: $store.useCase) {
                ForEach(SessionUseCase.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .frame(width: 122)
            .controlSize(.small)
            .help("Switch session use case")

            // Glass transparency slider
            HStack(spacing: 5) {
                Image(systemName: "drop.halffull")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.75))
                Slider(value: $store.glassTransparency, in: 0.0...0.92)
                    .frame(width: 68)
                    .controlSize(.mini)
                    .tint(.white.opacity(0.85))
                Text("\(Int(store.glassTransparency * 100))%")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.60))
                    .frame(width: 26, alignment: .trailing)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .help("Glass transparency")

            Picker("Layout", selection: $store.layoutMode) {
                ForEach(HUDLayoutMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 184)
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
                        .fill(Color.white.opacity(0.18))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .help("Answer latest question (⌘⇧A)")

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
                        .fill(store.isCapturing ? Color.red.opacity(0.75) : accentColor.opacity(0.24))
                        .overlay(
                            Capsule().strokeBorder(
                                store.isCapturing ? Color.red.opacity(0.5) : accentColor.opacity(0.55),
                                lineWidth: 0.8
                            )
                        )
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(store.isStarting)

            IconHUDButton(systemName: "magnifyingglass", isActive: showSearch, accent: accentColor, help: "Filter transcript") {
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

            IconHUDButton(systemName: "slider.horizontal.3", isActive: showSetup, accent: accentColor, help: "Profile, AI & display settings") {
                showSetup.toggle()
                if !showSetup { focusedField = nil }
            }

            IconHUDButton(systemName: "cursorarrow.rays", isActive: store.isClickThrough, accent: accentColor, help: "Ghost Click-Through (⌘⇧G)") {
                store.isClickThrough.toggle()
            }

            IconHUDButton(
                systemName: store.isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                isActive: store.isExpanded,
                accent: accentColor,
                help: store.isExpanded ? "Restore window size" : "Enlarge window"
            ) {
                store.onToggleExpandRequested?()
            }

            IconHUDButton(systemName: "eye.slash", isActive: false, accent: accentColor, help: "Hide overlay (⌘⇧H)") {
                store.onToggleVisibilityRequested?()
            }

            IconHUDButton(systemName: "xmark", isActive: false, accent: accentColor, help: "Quit HideMe") {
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
            TextField("Filter transcript…", text: $store.searchQuery)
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
        .background(Color.white.opacity(0.04))
        .overlay(Divider().opacity(0.16), alignment: .bottom)
    }

    // MARK: - Unified Tabbed Setup Drawer

    private var unifiedSetupDrawer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Setup Tab", selection: $setupTab) {
                    ForEach(SetupTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
                .controlSize(.small)

                Spacer()

                if setupTab == .profile {
                    Button("PM Defaults") {
                        store.resetProfileToPMDefaults()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else if setupTab == .display {
                    Button("Verify Stealth") {
                        store.onVerifyStealthRequested?()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            switch setupTab {
            case .profile:
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Target Role (e.g. Product Manager)", text: $store.profile.role)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .focused($focusedField, equals: .profileField)
                        TextField("Target Company / Situation", text: $store.profile.company)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .focused($focusedField, equals: .profileField)
                    }

                    TextField("Background / Projects…", text: $store.profile.resumeHighlights, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...3)
                        .controlSize(.small)
                        .focused($focusedField, equals: .profileField)

                    TextField("Master Prompt / Speaking Style…", text: $store.profile.customMasterPrompt, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...3)
                        .controlSize(.small)
                        .focused($focusedField, equals: .profileField)
                }

            case .ai:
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
                            SecureField("Paste AIza... key (Keychain)", text: $store.geminiAPIKey)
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
                }

            case .display:
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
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
                                .tint(accentColor)
                        }

                        Picker("Language", selection: $store.selectedLocaleID) {
                            ForEach(store.availableLocaleIDs, id: \.self) { id in
                                Text(Locale(identifier: id).localizedString(forIdentifier: id) ?? id)
                                    .tag(id)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 160)
                        .controlSize(.small)

                        Picker("Engine", selection: $store.backend) {
                            ForEach(SystemAudioBackend.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 195)
                        .controlSize(.small)

                        Spacer()

                        Toggle("Ghost (⌘⇧G)", isOn: $store.isClickThrough)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11))
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.28))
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

    // MARK: - Main Content (Split / Transcript / Answers)

    @ViewBuilder
    private var mainContentArea: some View {
        Group {
            switch store.layoutMode {
            case .split:
                HSplitView {
                    transcriptPane
                        .frame(minWidth: 230, idealWidth: 320, maxWidth: 460)
                    copilotPane
                        .frame(minWidth: 380, idealWidth: 740)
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
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if store.filteredSegments.isEmpty && store.volatileSystemText.isEmpty && store.volatileMicText.isEmpty {
                            emptyTranscriptView
                        } else {
                            ForEach(store.filteredSegments) { segment in
                                TranscriptRow(segment: segment, fontSize: max(12.5, store.fontSize - 2.5), accent: accentColor) {
                                    store.answerQuestion(segment.text)
                                }
                                .id(segment.id)
                            }

                            if !store.volatileSystemText.isEmpty {
                                VolatileRow(text: store.volatileSystemText, fontSize: max(12.5, store.fontSize - 2.5), accent: accentColor)
                                    .id("volatile-sys")
                            }
                            if !store.volatileMicText.isEmpty {
                                VolatileRow(text: store.volatileMicText, fontSize: max(12.5, store.fontSize - 2.5), accent: .purple)
                                    .id("volatile-mic")
                            }
                        }
                        Color.clear
                            .frame(height: 2)
                            .id("bottom-anchor")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .scrollIndicators(.visible)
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

                if !store.filteredSegments.isEmpty {
                    Button {
                        autoScrollTranscript.toggle()
                        if autoScrollTranscript {
                            withAnimation { proxy.scrollTo("bottom-anchor", anchor: .bottom) }
                        }
                    } label: {
                        Image(systemName: autoScrollTranscript ? "arrow.down.circle.fill" : "pause.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(autoScrollTranscript ? accentColor : Color.yellow)
                            .padding(6)
                            .background(Circle().fill(Color.black.opacity(0.45)))
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .help(autoScrollTranscript ? "Auto-scroll ON" : "Auto-scroll paused")
                }
            }
        }
    }

    private var emptyTranscriptView: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: 20)
    }

    // MARK: - Answer Workspace Pane

    private var activeAnswer: CopilotAnswer? {
        guard !store.answers.isEmpty else { return nil }
        let safeIdx = min(max(0, store.selectedAnswerIndex), store.answers.count - 1)
        return store.answers[safeIdx]
    }

    private var copilotPane: some View {
        VStack(spacing: 0) {
            // Clean Ask + Flow + History Bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))

                TextField("Ask a question or paste a coding prompt…", text: $store.manualQuestionText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.95))
                    .focused($focusedField, equals: .askInput)
                    .onSubmit {
                        store.submitManualQuestion()
                    }

                if !store.manualQuestionText.isEmpty {
                    Button {
                        store.submitManualQuestion()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 12).opacity(0.20)

                Button {
                    store.teleprompterFlow.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: store.teleprompterFlow ? "pause.fill" : "play.fill")
                            .font(.system(size: 9))
                        Text(store.teleprompterFlow ? "Flow" : "Manual")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(store.teleprompterFlow ? accentColor : .white.opacity(0.70))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Toggle gentle auto-scroll")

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
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.035))
            .overlay(Divider().opacity(0.15), alignment: .bottom)

            if let answer = activeAnswer {
                AnswerScrollViewport(
                    answer: answer,
                    fontSize: store.fontSize,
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
            SourceTogglePill(title: "SYS", isOn: $store.captureSystemAudio, color: accentColor)
            SourceTogglePill(title: "MIC", isOn: $store.captureMicrophone, color: .purple)

            HStack(spacing: 4) {
                Image(systemName: "globe")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
                Picker("Listen Language", selection: $store.selectedLocaleID) {
                    ForEach(store.availableLocaleIDs, id: \.self) { id in
                        Text(Locale(identifier: id).localizedString(forIdentifier: id) ?? id)
                            .tag(id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 165)
                .controlSize(.mini)
                .help("Audio listening language (answers are always in English)")
            }

            Spacer()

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

// MARK: - Scrollable Answer Viewport (White Text + Code Blocks + Scrollbar)

private struct AnswerScrollViewport: View {
    let answer: CopilotAnswer
    let fontSize: Double
    let isFlowing: Bool
    let scrollSpeed: Double
    let onRefine: (AnswerLengthStyle) -> Void
    let onCopy: () -> Void

    @State private var scrollPosition = ScrollPosition(y: 0)
    @State private var contentHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 300
    @State private var currentY: CGFloat = 0
    @State private var isHoveringText = false
    @State private var scrollFinished = false
    @State private var resetToken = UUID()

    private var isCodeAnswer: Bool {
        answer.answerText.contains("```") || QuestionDetector.isCodingQuestion(answer.question)
    }

    private var shouldRunScrollLoop: Bool {
        isFlowing
        && !isCodeAnswer
        && !isHoveringText
        && !scrollFinished
        && !scrollPosition.isPositionedByUser
        && !answer.answerText.isEmpty
        && contentHeight > viewportHeight
    }

    private var scrollTaskID: String {
        "\(answer.id.uuidString)-\(resetToken.uuidString)-\(shouldRunScrollLoop)"
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let vh = geo.size.height

                Group {
                    if answer.answerText.isEmpty && answer.isStreaming {
                        VStack {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical) {
                            FormattedAnswerBody(text: answer.answerText, fontSize: fontSize)
                                .frame(maxWidth: 780, alignment: .leading)
                                .padding(.horizontal, 24)
                                .padding(.top, 16)
                                .padding(.bottom, 32)
                                .frame(width: max(100, geo.size.width - 14), alignment: .leading)
                                .background(
                                    GeometryReader { inner in
                                        Color.clear
                                            .preference(key: ContentHeightKey.self, value: inner.size.height)
                                    }
                                )
                        }
                        .scrollPosition($scrollPosition)
                        .scrollIndicators(.visible)
                    }
                }
                .frame(width: geo.size.width, height: vh, alignment: .topLeading)
                .onHover { hovering in
                    isHoveringText = hovering
                }
                .onAppear { viewportHeight = vh }
                .onChange(of: vh) { _, newVal in viewportHeight = newVal }
                .onPreferenceChange(ContentHeightKey.self) { h in
                    contentHeight = h
                    if answer.isStreaming && scrollFinished {
                        scrollFinished = false
                    }
                }
            }

            // Quiet bottom action bar inside answer pane
            HStack(spacing: 6) {
                SmallPillAction(title: "↺") {
                    resetToTop()
                }
                .help("Scroll back to top")

                Spacer()

                SmallPillAction(title: "Spoken") { onRefine(.spoken) }
                SmallPillAction(title: "Bullets") { onRefine(.concise) }
                SmallPillAction(title: "Deeper") { onRefine(.detailed) }
                SmallPillAction(title: "Code") { onRefine(.codeFirst) }
                SmallPillAction(title: "Copy", action: onCopy)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.025))
            .overlay(Divider().opacity(0.12), alignment: .top)
        }
        .task(id: scrollTaskID) {
            guard shouldRunScrollLoop else { return }
            var lastTick = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                if Task.isCancelled || scrollPosition.isPositionedByUser { break }
                let now = Date()
                let dt = min(now.timeIntervalSince(lastTick), 0.1)
                lastTick = now

                let maxScroll = max(0, contentHeight - viewportHeight)
                let base = scrollPosition.y ?? currentY
                let next = base + CGFloat(scrollSpeed * dt)

                if next >= maxScroll && !answer.isStreaming {
                    currentY = maxScroll
                    scrollPosition.scrollTo(y: maxScroll)
                    scrollFinished = true
                    break
                } else {
                    currentY = min(next, maxScroll)
                    scrollPosition.scrollTo(y: currentY)
                }
            }
        }
        .onChange(of: answer.id) { _, _ in
            resetToTop()
        }
        .onChange(of: answer.answerText) { _, _ in
            if scrollFinished && answer.isStreaming {
                scrollFinished = false
            }
        }
        .onChange(of: resetToken) { _, _ in
            currentY = 0
            scrollFinished = false
            scrollPosition = ScrollPosition(y: 0)
        }
    }

    private func resetToTop() {
        resetToken = UUID()
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private enum AnswerBlock: Equatable {
    case prose(String)
    case code(language: String, code: String)
}

private struct FormattedAnswerBody: View {
    let text: String
    let fontSize: Double

    @State private var blocks: [AnswerBlock] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let content):
                    ProseParagraphsView(text: content, fontSize: fontSize)
                case .code(let language, let code):
                    CodeBlockCard(language: language, code: code, fontSize: max(12.5, fontSize - 1.5))
                }
            }
        }
        .textSelection(.enabled)
        .onAppear { parseBlocks() }
        .onChange(of: text) { _, _ in parseBlocks() }
    }

    private func parseBlocks() {
        var result: [AnswerBlock] = []
        let lines = text.components(separatedBy: "\n")
        var proseLines: [String] = []
        var codeLines: [String] = []
        var inCode = false
        var currentLang = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    let codeText = codeLines.joined(separator: "\n")
                    if !codeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        result.append(.code(language: currentLang, code: codeText))
                    }
                    codeLines.removeAll()
                    currentLang = ""
                    inCode = false
                } else {
                    let proseText = proseLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !proseText.isEmpty {
                        result.append(.prose(proseText))
                    }
                    proseLines.removeAll()
                    currentLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
            } else if inCode {
                codeLines.append(line)
            } else {
                proseLines.append(line)
            }
        }

        if inCode {
            let codeText = codeLines.joined(separator: "\n")
            if !codeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.code(language: currentLang, code: codeText))
            }
        } else {
            let proseText = proseLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !proseText.isEmpty {
                result.append(.prose(proseText))
            }
        }

        blocks = result
    }
}

private struct ProseParagraphsView: View {
    let text: String
    let fontSize: Double

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    if let attr = try? AttributedString(markdown: trimmed, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                        Text(attr)
                            .font(.system(size: fontSize, weight: .regular))
                            .lineSpacing(5)
                            .foregroundStyle(.white.opacity(0.96))
                            .shadow(color: .black.opacity(0.55), radius: 1, x: 0, y: 1)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(trimmed)
                            .font(.system(size: fontSize, weight: .regular))
                            .lineSpacing(5)
                            .foregroundStyle(.white.opacity(0.96))
                            .shadow(color: .black.opacity(0.55), radius: 1, x: 0, y: 1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

private struct CodeBlockCard: View {
    let language: String
    let code: String
    let fontSize: Double

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "CODE" : language.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Text(copied ? "Copied" : "Copy")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.06))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: fontSize, weight: .regular, design: .monospaced))
                    .lineSpacing(4)
                    .foregroundStyle(Color(white: 0.96))
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(Color.black.opacity(0.58))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
        )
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
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(segment.source.label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill((segment.source == .system ? accent : Color.purple).opacity(0.18))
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
                        .foregroundStyle(.white.opacity(0.85))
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
                .foregroundStyle(.white.opacity(0.78))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

private struct VolatileRow: View {
    let text: String
    let fontSize: Double
    let accent: Color

    var body: some View {
        Text(text)
            .font(.system(size: fontSize))
            .italic()
            .foregroundStyle(.white.opacity(0.72))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(accent.opacity(0.10))
            )
    }
}

private struct LevelMeterPill: View {
    let level: Float
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule()
                    .fill(color)
                    .frame(width: max(2, geo.size.width * CGFloat(level)))
            }
        }
        .frame(width: 24, height: 5)
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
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
