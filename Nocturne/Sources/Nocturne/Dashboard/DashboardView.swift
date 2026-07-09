import SwiftUI
import Charts
import UniformTypeIdentifiers

/// Panel de control principal: rediseñado con el tema oscuro premium "Nocturne"
struct DashboardView: View {
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var appProfiles = AppProfileStore.shared
    @ObservedObject private var snippetStore = SnippetStore.shared

    @State private var currentTab: SidebarTab = .home
    @State private var search = ""
    @State private var filter: Filter = .all
    @State private var confirmClear = false
    @State private var micOK = Permissions.microphoneGranted
    @State private var axOK = Permissions.ensureAccessibility(prompt: false)
    
    @ObservedObject private var ollamaManager = OllamaModelManager.shared
    
    struct HelpMessage: Identifiable, Codable {
        var id = UUID()
        enum Role: String, Codable { case user, assistant, system }
        let role: Role
        let text: String
    }
    
    @State private var helpChatMessages: [HelpMessage] = [
        HelpMessage(role: .assistant, text: L.string("Welcome to Nocturne Help. Ask me anything about how the app works, keyboard shortcuts, or how to configure it!"))
    ]
    @State private var helpChatInput = ""
    @State private var helpChatLoading = false
    
    @State private var insightsSubTab: Int = 0 
    @State private var settingsSubTab: Int = 0 
    
    @State private var customPromptName = ""
    @State private var customPromptContent = ""
    @State private var showCreateTransform = false
    
    @State private var scratchpadSelectedNoteIndex: Int? = nil
    @AppStorage("scratchpadText") private var scratchpadText = ""
    @AppStorage("recentNotesString") private var recentNotesString: String = "Nota rápida: Revisar la configuración del ASR de Parakeet hoy por la tarde.|||Idea de app: Crear un cliente de correo electrónico impulsado por voz que funcione localmente en macOS."
    
    private var recentNotes: [String] {
        get { recentNotesString.components(separatedBy: "|||").filter { !$0.isEmpty } }
        set { recentNotesString = newValue.joined(separator: "|||") }
    }
    
    struct CustomTransformDef: Codable, Identifiable {
        var id = UUID()
        var title: String
        var instructions: String
    }
    @AppStorage("customTransformsData") private var customTransformsData: Data = Data()
    private var customTransforms: [CustomTransformDef] {
        get { (try? JSONDecoder().decode([CustomTransformDef].self, from: customTransformsData)) ?? [] }
        set { if let data = try? JSONEncoder().encode(newValue) { customTransformsData = data } }
    }

    private let permissionsTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    private var aiAvailable: Bool { FoundationModelsCleaner.isAvailable }

    enum SidebarTab: String, CaseIterable {
        case home = "Home"
        case insights = "Insights"
        case dictionary = "Dictionary"
        case snippets = "Snippets"
        case transforms = "Transforms"
        case scratchpad = "Scratchpad"
        case settings = "Settings"
        case help = "Help"
        
        var icon: String {
            switch self {
            case .home: return "home"
            case .insights: return "insights"
            case .dictionary: return "menu_book"
            case .snippets: return "code"
            case .transforms: return "auto_fix_high"
            case .scratchpad: return "note_alt"
            case .settings: return "settings"
            case .help: return "help"
            }
        }
    }

    enum Filter: String, CaseIterable {
        case all, dictation, aiOnly
        var label: String {
            switch self {
            case .all: return L.string("All")
            case .dictation: return L.string("Dictation")
            case .aiOnly: return L.string("IA")
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarView
            contentView
        }
        .frame(minWidth: 1024, minHeight: 700)
        .preferredColorScheme(.dark)
        .background(FlowTheme.bg)
        .onReceive(permissionsTimer) { _ in
            micOK = Permissions.microphoneGranted
            axOK = Permissions.ensureAccessibility(prompt: false)
        }
        .alert(L.string("Clear History?"), isPresented: $confirmClear) {
            Button(L.string("Clear All"), role: .destructive) { history.clearAll() }
            Button(L.string("Cancel"), role: .cancel) {}
        } message: {
            Text(L.string("This action cannot be undone."))
        }
        .onChange(of: settings.appLanguage) {
            if helpChatMessages.count == 1 && helpChatMessages[0].role == .assistant {
                helpChatMessages = [
                    HelpMessage(role: .assistant, text: L.string("Welcome to Nocturne Help. Ask me anything about how the app works, keyboard shortcuts, or how to configure it!"))
                ]
            }
        }
    }

    // MARK: - Sidebar Layout
    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nocturne")
                        .font(.system(size: 20, weight: .bold, design: .default))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("PRODUCTIVITY SUITE"))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(FlowTheme.textMuted)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 32)
            .padding(.bottom, 32)
            
            // Navegación principal
            ScrollView {
                VStack(spacing: 4) {
                    ForEach([SidebarTab.home, .insights, .dictionary, .snippets, .transforms, .scratchpad], id: \.self) { tab in
                        sidebarItem(tab)
                    }
                }
                .padding(.horizontal, 16)
            }
            
            Spacer()
            
            // Pie de página
            VStack(spacing: 4) {
                sidebarItem(.settings)
                sidebarItem(.help)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .frame(width: 260)
        .background(FlowTheme.sidebar.opacity(0.85))
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle().frame(width: 1).foregroundStyle(FlowTheme.border),
            alignment: .trailing
        )
    }
    
    private func sidebarItem(_ tab: SidebarTab) -> some View {
        Button {
            currentTab = tab
        } label: {
            HStack(spacing: 12) {
                Image(systemName: tab.icon)
                    .font(.system(size: 18, weight: currentTab == tab ? .bold : .regular))
                Text(L.string(tab.rawValue))
                    .font(.system(size: 15, weight: .medium))
                if tab == .help {
                    Text(L.string("AI"))
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(FlowTheme.accent.opacity(0.2), in: Capsule())
                        .foregroundStyle(FlowTheme.accent)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .background(currentTab == tab ? FlowTheme.card : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .foregroundColor(currentTab == tab ? FlowTheme.accent : FlowTheme.textMuted)
            .overlay(
                Group {
                    if currentTab == tab {
                        Rectangle()
                            .fill(FlowTheme.accent)
                            .frame(width: 3)
                            .transition(.opacity)
                    }
                },
                alignment: .trailing
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: currentTab)
        }
        .buttonStyle(.plain)
    }

    private var contentView: some View {
        ZStack {
            FlowTheme.bg.ignoresSafeArea()
            
            Group {
                switch currentTab {
                case .home: homeTab.transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .insights: insightsTab.transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .dictionary: VocabularyView().transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .snippets: snippetsTab.transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .transforms: transformsTab.transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .scratchpad: scratchpadTab.transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .settings: settingsTab.transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .help: helpTab.transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
            .id(currentTab) // Force view recreation for smooth transition
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: currentTab)
    }

    // MARK: - 1. Home Tab
    private var homeTab: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                greetingHeader
                if settings.aiEngine == .ollama {
                    if !ollamaManager.isOllamaInstalled {
                        homeOllamaWarning(L.string("Ollama is not installed. Click here to download."))
                    } else if !ollamaManager.isOllamaRunning {
                        homeOllamaWarning(L.string("Ollama is not running. Click here to launch it."))
                    } else if !ollamaManager.isModelInstalled(settings.ollamaModel) {
                        homeOllamaWarning(String(format: L.string("Model '%@' is not downloaded. Click here to install it locally."), settings.ollamaModel))
                    }
                }
                searchAndFilterBar
                Divider().background(FlowTheme.border)
                dictationsList
            }
            .frame(maxWidth: .infinity)
            
            Divider().background(FlowTheme.border)
            
            rightStatsPanel
                .frame(width: 280)
                .background(FlowTheme.bg)
        }
    }
    
    private func homeOllamaWarning(_ text: String) -> some View {
        Button {
            currentTab = .settings
            settingsSubTab = 0
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 16))
                Text(text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(FlowTheme.text)
                Spacer()
                Text(L.string("Fix in Settings")).font(.system(size: 11, weight: .bold)).foregroundStyle(FlowTheme.accent)
                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(FlowTheme.textMuted)
            }
            .padding(14)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.3), lineWidth: 1))
            .padding(.horizontal, 32)
            .padding(.bottom, 16)
        }
        .buttonStyle(.plain)
    }

    private var greetingHeader: some View {
        let userName = NSFullUserName().isEmpty ? "friend" : NSFullUserName()
        return Text("\(L.string("Welcome back, "))\(userName)")
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(FlowTheme.text)
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 12)
    }

    private var searchAndFilterBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(FlowTheme.textMuted)
                TextField(L.string("Search dictations..."), text: $search)
                    .textFieldStyle(.plain)
                    .foregroundStyle(FlowTheme.text)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(FlowTheme.border, lineWidth: 1))
            
            Picker("", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            
            Button(role: .destructive) { confirmClear = true } label: {
                Image(systemName: "trash").foregroundStyle(FlowTheme.textMuted)
            }
            .buttonStyle(.plain)
            .disabled(history.records.isEmpty)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 16)
    }

    private var dictationsList: some View {
        ScrollView {
            if filteredRecords.isEmpty {
                VStack(spacing: 16) {
                    Spacer()
                    Image(systemName: "waveform.slash")
                        .font(.system(size: 48, weight: .ultraLight))
                        .foregroundStyle(FlowTheme.border)
                    Text(L.string("No dictations yet"))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("Start talking or adjust your search filters."))
                        .font(.system(size: 14))
                        .foregroundStyle(FlowTheme.textMuted)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 300)
            } else {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(groupedRecords, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(FlowTheme.textMuted)
                                .padding(.horizontal, 32)
                                .padding(.top, 16)
                            
                            ForEach(group.records) { record in
                                HistoryItemRow(record: record, onDelete: { history.delete(record) })
                                    .padding(.horizontal, 32)
                                Divider().background(FlowTheme.border).padding(.horizontal, 32)
                            }
                        }
                    }
                }
                .padding(.vertical, 12)
            }
        }
    }

    private var rightStatsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text(L.string("Stats"))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(FlowTheme.text)
                    .padding(.top, 32)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(formatWordCount(totalWords))
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("TOTAL WORDS"))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(FlowTheme.textMuted)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(avgWPM)")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("WPM (AVG)"))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(FlowTheme.textMuted)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(dayStreak) \(L.string("days"))")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("STREAK"))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(FlowTheme.textMuted)
                }
                
                Divider().background(FlowTheme.border)
                
                VStack(alignment: .leading, spacing: 12) {
                    Text(L.string("Your Voice Profile"))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("Discover how you use your voice."))
                        .font(.system(size: 13))
                        .foregroundStyle(FlowTheme.textMuted)
                    
                    let progress = Double(totalWords % 1500) / 1500.0
                    let remaining = 1500 - (totalWords % 1500)
                    
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(FlowTheme.accent)
                    
                    Text("\(L.string("Unlocks in "))\(remaining)\(L.string(" words"))")
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.textMuted)
                }
                .padding(16)
                .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(FlowTheme.border, lineWidth: 1))
            }
            .padding(.horizontal, 24)
        }
    }

    // MARK: - 2. Insights Tab
    private var insightsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(L.string("Insights"))
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(FlowTheme.text)
                    .padding(.top, 32)
                
                Picker("", selection: $insightsSubTab) {
                    Text(L.string("Your Usage")).tag(0)
                    Text(L.string("Your Voice")).tag(1)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
                
                if insightsSubTab == 0 {
                    yourUsageView
                } else {
                    yourVoiceView
                }
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 32)
        }
    }

    private var yourUsageView: some View {
        VStack(spacing: 24) {
            HStack(spacing: 24) {
                // Card 1: Words Per Minute
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L.string("WORDS PER MINUTE"))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(FlowTheme.textMuted)
                        Text("\(avgWPM)")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(FlowTheme.text)
                        Text(L.string("Your average speaking rate."))
                            .font(.system(size: 11))
                            .foregroundStyle(FlowTheme.textMuted)
                            .lineLimit(2)
                        Spacer()
                    }
                    Spacer()
                    CircularProgressRing(value: min(1.0, Double(avgWPM) / 200.0), label: "\(avgWPM)")
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
                
                // Card 2: Fixes Made
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L.string("FIXES MADE BY FLOW"))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(FlowTheme.textMuted)
                        Text("\(totalFixesCount)")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(FlowTheme.text)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(totalFixesCount) \(L.string("words corrected"))")
                                .font(.system(size: 11))
                                .foregroundStyle(FlowTheme.textMuted)
                            Text("\(max(0, totalFixesCount / 10)) \(L.string("dictionary fixes"))")
                                .font(.system(size: 11))
                                .foregroundStyle(FlowTheme.textMuted)
                        }
                        Spacer()
                    }
                    Spacer()
                    ZStack {
                        Circle().stroke(FlowTheme.sidebar, lineWidth: 6)
                        Circle().trim(from: 0, to: 0.75).stroke(Color.purple, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "sparkles").font(.system(size: 18)).foregroundStyle(Color.purple)
                    }
                    .frame(width: 60, height: 60)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
                
                // Card 3: Total Words
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L.string("TOTAL WORDS DICTATED"))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(FlowTheme.textMuted)
                        Text("\(totalWords)")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(FlowTheme.text)
                        Text(taglineForWords(totalWords))
                            .font(.system(size: 11))
                            .foregroundStyle(FlowTheme.textMuted)
                            .lineLimit(3)
                        Spacer()
                    }
                    Spacer()
                    ZStack {
                        Circle().stroke(FlowTheme.sidebar, lineWidth: 6)
                        Circle().trim(from: 0, to: 0.6).stroke(FlowTheme.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "doc.text.fill").font(.system(size: 18)).foregroundStyle(FlowTheme.accent)
                    }
                    .frame(width: 60, height: 60)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
            }
            
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(L.string("Desktop usage"))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(FlowTheme.text)
                        Spacer()
                        Text("\(L.string("APPS USED | "))\(uniqueAppsCount)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(FlowTheme.textMuted)
                    }
                    DesktopUsageBarChart(records: history.records)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
                
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("\(dayStreak) \(L.string("day streak"))")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(FlowTheme.text)
                        Spacer()
                        Text("\(L.string("LONGEST | "))\(longestStreak)\(L.string(" DAYS"))")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(FlowTheme.textMuted)
                    }
                    ActivityCalendarView(records: history.records)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
            }
        }
    }

    private var yourVoiceView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "chart.bar.fill")
                    .font(.title)
                    .foregroundStyle(FlowTheme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.string("Voice Profile Analysis"))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("Understand your pacing, volume, and word patterns."))
                        .font(.system(size: 14))
                        .foregroundStyle(FlowTheme.textMuted)
                }
            }
            .padding(.top, 16)
            Divider().background(FlowTheme.border)
            Text(L.string("Coming soon: Local intonation and clarity analysis."))
                .font(.system(size: 14))
                .foregroundStyle(FlowTheme.textMuted)
            
            HStack(spacing: 4) {
                ForEach(0..<32) { index in
                    let height = CGFloat.random(in: 10...70)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(FlowTheme.border)
                        .frame(width: 4, height: height)
                }
            }
            .frame(height: 100)
            .frame(maxWidth: .infinity)
            .padding()
            .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
        }
    }

    // MARK: - 4. Snippets Tab
    private var snippetsTab: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.string("Snippets"))
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(FlowTheme.text)
                }
                Spacer()
                Button { SnippetStore.shared.add() } label: {
                    Label(L.string("Add new"), systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(FlowTheme.text)
                .foregroundStyle(FlowTheme.bg)
            }
            .padding(.horizontal, 32)
            .padding(.top, 32)
            
            if snippetStore.snippets.isEmpty {
                VStack(spacing: 16) {
                    Spacer()
                    Image(systemName: "text.quote")
                        .font(.system(size: 48, weight: .ultraLight))
                        .foregroundStyle(FlowTheme.border)
                    Text(L.string("No snippets created"))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("Create shortcuts for email signatures, names, or repetitive phrases."))
                        .font(.system(size: 14))
                        .foregroundStyle(FlowTheme.textMuted)
                        .multilineTextAlignment(.center)
                    Button(L.string("Create your first snippet")) { SnippetStore.shared.add() }
                        .buttonStyle(.borderedProminent)
                        .tint(FlowTheme.text)
                        .foregroundStyle(FlowTheme.bg)
                        .padding(.top, 8)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 400)
            } else {
                List {
                    HStack {
                        Text(L.string("TRIGGER (SAY THIS...)")).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(FlowTheme.textMuted).frame(maxWidth: .infinity, alignment: .leading)
                        Text(L.string("TEXT (WRITES THIS...)")).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(FlowTheme.textMuted).frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: 40)
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .padding(.horizontal, 8)
                    .padding(.top, 16)
                    
                    ForEach($snippetStore.snippets) { $snippet in
                        HStack(spacing: 16) {
                            TextField(L.string("e.g. my email"), text: $snippet.trigger)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14, weight: .medium, design: .monospaced))
                                .frame(maxWidth: .infinity)
                            TextField(L.string("e.g. you@example.com"), text: $snippet.text)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14))
                                .frame(maxWidth: .infinity)
                            Button(role: .destructive) { snippetStore.delete($snippet.wrappedValue) } label: {
                                Image(systemName: "trash").foregroundStyle(.red.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 8)
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(FlowTheme.border)
                    }
                }
                .listStyle(.plain)
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - 5. Transforms Tab
    private var transformsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(L.string("Transforms"))
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(FlowTheme.text)
                    Text(L.string("BETA"))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L.string("Create New")) { showCreateTransform = true }
                        .buttonStyle(.bordered)
                }
                .padding(.top, 32)
                
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280))], spacing: 24) {
                    TransformGridCard(title: L.string("Polish"), desc: L.string("Fix grammar, improve flow, and elevate vocabulary without altering the original intent."), shortcut: "⌥ 1", icon: "edit_note")
                    TransformGridCard(title: L.string("Prompt Engineer"), desc: L.string("Restructure rough ideas into highly specific, directive prompts optimized for LLM consumption."), shortcut: "⌥ 2", icon: "terminal")
                    
                    ForEach(customTransforms) { transform in
                        TransformGridCard(title: transform.title, desc: transform.instructions, shortcut: "Custom", icon: "wand.and.stars")
                    }
                    
                    Button { showCreateTransform = true } label: {
                        VStack(spacing: 16) {
                            Image(systemName: "plus")
                                .font(.system(size: 32))
                                .foregroundStyle(FlowTheme.textMuted)
                            Text(L.string("Create your own"))
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(FlowTheme.text)
                            Text(L.string("Define custom instructions and shortcuts for repetitive text tasks."))
                                .font(.system(size: 14))
                                .foregroundStyle(FlowTheme.textMuted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 240)
                        .padding(24)
                        .background(Color.clear, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6])).foregroundStyle(FlowTheme.border))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 32)
            .sheet(isPresented: $showCreateTransform) {
                createTransformSheet
            }
        }
    }
    
    private var createTransformSheet: some View {
        VStack(spacing: 24) {
            Text(L.string("Create Custom Transform")).font(.system(size: 20, weight: .bold))
            VStack(alignment: .leading, spacing: 8) {
                Text(L.string("Transform Name")).font(.system(size: 12, weight: .bold, design: .monospaced))
                TextField(L.string("e.g. Translate to French"), text: $customPromptName).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L.string("Instructions (Prompt)")).font(.system(size: 12, weight: .bold, design: .monospaced))
                TextEditor(text: $customPromptContent)
                    .frame(height: 120)
                    .padding(4)
                    .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(FlowTheme.border, lineWidth: 1))
            }
            HStack {
                Button(L.string("Cancel")) { showCreateTransform = false }
                Spacer()
                Button(L.string("Create")) { 
                    var transforms = customTransforms
                    transforms.append(CustomTransformDef(title: customPromptName, instructions: customPromptContent))
                    if let data = try? JSONEncoder().encode(transforms) { customTransformsData = data }
                    customPromptName = ""
                    customPromptContent = ""
                    showCreateTransform = false 
                }
                    .buttonStyle(.borderedProminent)
                    .disabled(customPromptName.isEmpty || customPromptContent.isEmpty)
            }
        }
        .padding(32)
        .frame(width: 450, height: 400)
        .background(FlowTheme.bg)
    }

    // MARK: - 6. Scratchpad Tab
    private var scratchpadTab: some View {
        HStack(spacing: 0) {
            // LEFT COLUMN: Note List
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(L.string("Notes"))
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(FlowTheme.text)
                    Spacer()
                    Button {
                        scratchpadSelectedNoteIndex = nil
                        scratchpadText = ""
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 18))
                            .foregroundStyle(FlowTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .help(L.string("Create New Note"))
                }
                .padding(.horizontal, 24)
                .padding(.top, 32)
                
                ScrollView {
                    VStack(spacing: 12) {
                        if recentNotes.isEmpty {
                            Text(L.string("No notes yet."))
                                .font(.system(size: 14))
                                .foregroundStyle(FlowTheme.textMuted)
                                .padding(.top, 40)
                        } else {
                            ForEach(Array(recentNotes.enumerated()), id: \.offset) { index, note in
                                Button {
                                    scratchpadSelectedNoteIndex = index
                                    scratchpadText = note
                                } label: {
                                    HStack(alignment: .top) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(note.components(separatedBy: "\n").first ?? L.string("Notes"))
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(scratchpadSelectedNoteIndex == index ? .white : FlowTheme.text)
                                                .lineLimit(1)
                                            
                                            Text(note.replacingOccurrences(of: "\n", with: " "))
                                                .font(.system(size: 13))
                                                .foregroundStyle(scratchpadSelectedNoteIndex == index ? .white.opacity(0.8) : FlowTheme.textMuted)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                        Spacer()
                                        
                                        Button(role: .destructive) {
                                            var notes = recentNotes
                                            notes.remove(at: index)
                                            recentNotesString = notes.joined(separator: "|||")
                                            if scratchpadSelectedNoteIndex == index {
                                                scratchpadSelectedNoteIndex = nil
                                                scratchpadText = ""
                                            } else if let selIdx = scratchpadSelectedNoteIndex, selIdx > index {
                                                scratchpadSelectedNoteIndex = selIdx - 1
                                            }
                                        } label: {
                                            Image(systemName: "trash")
                                                .foregroundStyle(scratchpadSelectedNoteIndex == index ? .white : FlowTheme.border)
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.top, 2)
                                    }
                                    .padding(16)
                                    .background(
                                        scratchpadSelectedNoteIndex == index 
                                            ? FlowTheme.accent 
                                            : FlowTheme.card, 
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(scratchpadSelectedNoteIndex == index ? .clear : FlowTheme.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 32)
                }
            }
            .frame(width: 320)
            .background(Color.black.opacity(0.15))
            
            // Divider
            Rectangle()
                .fill(FlowTheme.border)
                .frame(width: 1)
            
            // RIGHT COLUMN: Editor
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    if scratchpadSelectedNoteIndex != nil {
                        Text(L.string("Editing Note"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(FlowTheme.textMuted)
                    } else {
                        Text(L.string("New Note"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(FlowTheme.textMuted)
                    }
                    
                    Spacer()
                    
                    Button {
                        if !scratchpadText.isEmpty {
                            var notes = recentNotes
                            if let idx = scratchpadSelectedNoteIndex {
                                notes[idx] = scratchpadText
                            } else {
                                notes.insert(scratchpadText, at: 0)
                                scratchpadSelectedNoteIndex = 0
                            }
                            recentNotesString = notes.joined(separator: "|||")
                        }
                    } label: {
                        Text(scratchpadSelectedNoteIndex != nil ? L.string("Update Note") : L.string("Save Note"))
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(scratchpadText.isEmpty ? FlowTheme.card : FlowTheme.accent, in: Capsule())
                            .foregroundStyle(scratchpadText.isEmpty ? FlowTheme.textMuted : .white)
                    }
                    .buttonStyle(.plain)
                    .disabled(scratchpadText.isEmpty)
                }
                .padding(.horizontal, 32)
                .padding(.top, 32)
                .padding(.bottom, 24)
                
                TextEditor(text: $scratchpadText)
                    .font(.system(size: 16))
                    .scrollContentBackground(.hidden)
                    .padding(24)
                    .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
                    .padding(.horizontal, 32)
                    .padding(.bottom, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FlowTheme.bg)
        }
    }

    // MARK: - 7. Settings Tab
    private var settingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(L.string("Settings"))
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(FlowTheme.text)
                    .padding(.top, 32)
                
                Picker("", selection: $settingsSubTab) {
                    Text(L.string("General")).tag(0)
                    Text(L.string("App Profiles")).tag(1)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
                
                Group {
                    if settingsSubTab == 0 {
                        generalSettingsView
                            .transition(.opacity.combined(with: .move(edge: .leading)))
                    } else {
                        appProfilesSettingsView
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .id(settingsSubTab)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: settingsSubTab)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 32)
        }
    }

    private var generalSettingsView: some View {
        VStack(alignment: .leading, spacing: 24) {
            if !micOK || !axOK {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L.string("⚠️ Pending permissions")).font(.system(size: 16, weight: .semibold)).foregroundStyle(.orange)
                    if !micOK { HStack { Text(L.string("Microphone required.")).font(.system(size: 14)); Spacer(); Button(L.string("Grant")) { Permissions.openMicrophoneSettings() } } }
                    if !axOK { HStack { Text(L.string("Accessibility required.")).font(.system(size: 14)); Spacer(); Button(L.string("Grant")) { Permissions.ensureAccessibility(prompt: true); Permissions.openAccessibilitySettings() } } }
                }
                .padding(24)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
            }
            
            // Warn if Ollama is selected but not set up
            if settings.aiEngine == .ollama {
                if !ollamaManager.isOllamaInstalled {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L.string("Ollama is not installed. Click here to download."))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.orange)
                        Button(L.string("Download Ollama")) {
                            ollamaManager.launchOllama()
                        }
                    }
                    .padding(24)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                } else if !ollamaManager.isOllamaRunning {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L.string("Ollama is not running. Click here to launch it."))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.orange)
                        Button(L.string("Launch Ollama")) {
                            ollamaManager.launchOllama()
                        }
                    }
                    .padding(24)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                } else if !ollamaManager.isModelInstalled(settings.ollamaModel) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(String(format: L.string("Model '%@' is not downloaded. Click here to install it locally."), settings.ollamaModel))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.orange)
                        if ollamaManager.isDownloading {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: ollamaManager.downloadProgress)
                                    .progressViewStyle(.linear)
                                HStack {
                                    Text(ollamaManager.downloadStatus).font(.system(size: 12)).foregroundStyle(FlowTheme.textMuted)
                                    Spacer()
                                    Button(L.string("Cancel")) { ollamaManager.cancelDownload() }.buttonStyle(.link)
                                }
                            }
                        } else {
                            Button(L.string("Install Model")) {
                                ollamaManager.downloadModel(settings.ollamaModel)
                            }
                        }
                    }
                    .padding(24)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                }
            }
            
            // SYSTEM settings first (Language, Save History, Launch at Login)
            SettingsCard(title: L.string("System"), icon: "settings_system_daydream") {
                settingsRow(
                    title: L.string("Language"),
                    desc: L.string("Select the primary display and AI processing language."),
                    control: Picker("", selection: $settings.appLanguage) { ForEach(AppLanguage.allCases, id: \.self) { lang in Text(lang.label).tag(lang) } }.labelsHidden().fixedSize()
                )
                Divider().background(FlowTheme.border)
                settingsRow(
                    title: L.string("Save History"),
                    desc: L.string("Save transcription logs locally."),
                    control: Toggle("", isOn: $settings.saveHistory).labelsHidden()
                )
                Divider().background(FlowTheme.border)
                settingsRow(
                    title: L.string("Launch at Login"),
                    desc: L.string("Open Nocturne automatically when you log in."),
                    control: Toggle("", isOn: $settings.launchAtLogin).labelsHidden()
                )
            }
            
            SettingsCard(title: L.string("Dictation"), icon: "mic") {
                settingsRow(
                    title: L.string("Trigger Key"),
                    desc: L.string("Press and hold this key to dictate."),
                    control: Picker("", selection: $settings.triggerKey) { ForEach(TriggerKey.allCases, id: \.self) { key in Text(key.label).tag(key) } }.labelsHidden().fixedSize()
                )
                Divider().background(FlowTheme.border)
                settingsRow(
                    title: L.string("Insertion Method"),
                    desc: L.string("Choose how text is inserted into the active application."),
                    control: Picker("", selection: $settings.insertionMethod) { ForEach(SettingsStore.InsertionMethod.allCases, id: \.self) { method in Text(method.label).tag(method) } }.labelsHidden().fixedSize()
                )
                Divider().background(FlowTheme.border)
                settingsRow(
                    title: L.string("Voice Commands"),
                    desc: L.string("Convert phrases like 'new line' into punctuation."),
                    control: Toggle("", isOn: $settings.voiceCommands).labelsHidden()
                )
                Divider().background(FlowTheme.border)
                settingsRow(
                    title: L.string("Play Sounds"),
                    desc: L.string("Play sounds when starting and ending dictations."),
                    control: Toggle("", isOn: $settings.playSounds).labelsHidden()
                )
            }
            
            SettingsCard(title: L.string("AI Engine"), icon: "memory") {
                settingsRow(
                    title: L.string("Engine"),
                    desc: L.string("Choose the backend for the AI Assistant and cleanup."),
                    control: Picker("", selection: $settings.aiEngine) { ForEach(SettingsStore.AIEngine.allCases, id: \.self) { engine in Text(engine.label).tag(engine) } }.labelsHidden().fixedSize()
                )
                Divider().background(FlowTheme.border)
                settingsRow(
                    title: L.string("Voice Trigger Assistant"),
                    desc: L.string("Say 'assistant...' or 'oye ia...' to trigger AI commands."),
                    control: Toggle("", isOn: $settings.voiceTrigger).labelsHidden()
                )
                if settings.aiEngine == .ollama {
                    Divider().background(FlowTheme.border)
                    settingsRow(
                        title: L.string("Ollama Model"),
                        desc: L.string("Select the active model for Ollama generation."),
                        control: Picker("", selection: $settings.ollamaModel) {
                            if ollamaManager.installedModels.isEmpty {
                                Text(L.string("No models installed")).tag("")
                            } else {
                                ForEach(ollamaManager.installedModels, id: \.self) { model in
                                    Text(model).tag(model)
                                }
                            }
                            if !settings.ollamaModel.isEmpty && !ollamaManager.installedModels.contains(settings.ollamaModel) {
                                Text(settings.ollamaModel).tag(settings.ollamaModel)
                            }
                        }.labelsHidden().frame(maxWidth: 150)
                    )
                }
            }
            
            if settings.aiEngine == .ollama {
                SettingsCard(title: L.string("Ollama Model Downloader"), icon: "arrow.down.circle") {
                    Text(L.string("Download and install local models directly within Nocturne."))
                        .font(.system(size: 13))
                        .foregroundStyle(FlowTheme.textMuted)
                        .padding(.bottom, 8)
                    
                    if !ollamaManager.isOllamaInstalled {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(L.string("Ollama is not installed. Install it locally to run models inside the app."))
                                    .font(.system(size: 13))
                                Spacer()
                                if ollamaManager.isDownloadingBinary {
                                    Button(L.string("Cancel")) {
                                        ollamaManager.cancelBinaryDownload()
                                    }
                                } else {
                                    Button(L.string("Install Ollama in Nocturne")) {
                                        ollamaManager.downloadOllamaBinary()
                                    }
                                }
                            }
                            if ollamaManager.isDownloadingBinary {
                                VStack(alignment: .leading, spacing: 4) {
                                    ProgressView(value: ollamaManager.binaryDownloadProgress)
                                        .progressViewStyle(.linear)
                                    Text(ollamaManager.binaryDownloadStatus)
                                        .font(.system(size: 11))
                                        .foregroundStyle(FlowTheme.textMuted)
                                }
                                .padding(.top, 4)
                            }
                        }
                    } else if !ollamaManager.isOllamaRunning {
                        HStack {
                            Text(L.string("Ollama is not running. Click here to launch it."))
                                .font(.system(size: 13))
                            Spacer()
                            Button(L.string("Launch Ollama")) {
                                ollamaManager.launchOllama()
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(ollamaManager.recommendedModels) { model in
                                let isInstalled = ollamaManager.isModelInstalled(model.name)
                                let isActive = settings.ollamaModel == model.name
                                let isSilicon = OllamaModelManager.isAppleSilicon
                                let isRecommended = (isSilicon && model.name == "qwen3.5:4b") || (!isSilicon && model.name == "qwen2.5:0.5b")
                                let isSlowOnIntel = (!isSilicon && (model.name == "qwen2.5:3b" || model.name == "qwen3.5:4b" || model.name == "qwen2.5:7b"))
                                
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Text(model.displayName).font(.system(size: 14, weight: .semibold))
                                            Text("(\(model.size))").font(.system(size: 11)).foregroundStyle(FlowTheme.textMuted)
                                            if isInstalled {
                                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                            }
                                            if isRecommended {
                                                Text(L.string("Recommended"))
                                                    .font(.system(size: 9, weight: .bold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(FlowTheme.accent.opacity(0.15), in: Capsule())
                                                    .foregroundStyle(FlowTheme.accent)
                                            }
                                            if isSlowOnIntel {
                                                Text(L.string("Slow on Intel"))
                                                    .font(.system(size: 9, weight: .bold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.orange.opacity(0.15), in: Capsule())
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                        Text(L.string(model.description))
                                            .font(.system(size: 12))
                                            .foregroundStyle(FlowTheme.textMuted)
                                    }
                                    Spacer()
                                    if isInstalled {
                                        Button(isActive ? L.string("Selected") : L.string("Select")) {
                                            settings.ollamaModel = model.name
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(isActive ? FlowTheme.accent : FlowTheme.border)
                                        .disabled(isActive)
                                    } else {
                                        if ollamaManager.isDownloading && settings.ollamaModel == model.name {
                                            VStack(alignment: .trailing, spacing: 4) {
                                                ProgressView(value: ollamaManager.downloadProgress)
                                                    .progressViewStyle(.linear)
                                                    .frame(width: 80)
                                                Text(ollamaManager.downloadStatus).font(.system(size: 10)).foregroundStyle(FlowTheme.textMuted)
                                                Button(L.string("Cancel")) {
                                                    ollamaManager.cancelDownload()
                                                }.font(.system(size: 10)).buttonStyle(.plain)
                                            }
                                        } else {
                                            Button(L.string("Install")) {
                                                settings.ollamaModel = model.name
                                                ollamaManager.downloadModel(model.name)
                                            }
                                            .buttonStyle(.bordered)
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                                if model != ollamaManager.recommendedModels.last {
                                    Divider().background(FlowTheme.border)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    
    private func settingsRow<V: View>(title: String, desc: String, control: V) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(FlowTheme.text)
                Text(desc)
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.textMuted)
            }
            Spacer()
            control
        }
        .padding(.vertical, 4)
    }

    private var appProfilesSettingsView: some View {
        SettingsCard(title: L.string("App Profiles"), icon: "app.badge") {
            Text(L.string("Set specific cleanup modes per application.")).font(.system(size: 14)).foregroundStyle(FlowTheme.textMuted).padding(.bottom, 8)
            ForEach($appProfiles.profiles) { $profile in
                HStack {
                    if let icon = appIcon(for: profile.bundleID) { Image(nsImage: icon).resizable().frame(width: 24, height: 24) }
                    Text(profile.name).font(.system(size: 15, weight: .medium))
                    Spacer()
                    Picker("", selection: $profile.cleanup) {
                        Text(L.string("Literal")).tag(SettingsStore.CleanupMode.off)
                        Text(L.string("Rules")).tag(SettingsStore.CleanupMode.rules)
                        Text(L.string("IA")).tag(SettingsStore.CleanupMode.ai)
                    }.labelsHidden().fixedSize()
                    Button(role: .destructive) { appProfiles.delete(profile) } label: { Image(systemName: "trash").foregroundStyle(FlowTheme.border) }.buttonStyle(.plain)
                }
                .padding(.vertical, 8)
                Divider().background(FlowTheme.border)
            }
            Button { addAppProfile() } label: { Label(L.string("Add App..."), systemImage: "plus") }.buttonStyle(.bordered)
        }
    }

    // MARK: - 8. Help Tab
    // MARK: - 8. Help Tab
    private var helpTab: some View {
        HStack(alignment: .top, spacing: 32) {
            // Left Column: Shortcuts
            VStack(alignment: .leading, spacing: 24) {
                Text(L.string("Help & Permissions"))
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(FlowTheme.text)
                    .padding(.top, 32)
                
                SettingsCard(title: L.string("Keyboard Shortcuts"), icon: "keyboard") {
                    shortcutRow(L.string("Push-to-talk"), String(format: L.string("Hold %@"), settings.triggerKey.short))
                    shortcutRow(L.string("Hands-free Record"), String(format: L.string("%@ + Space"), settings.triggerKey.short))
                    shortcutRow(L.string("Literal Insert"), L.string("Shift while recording"))
                    shortcutRow(L.string("Activate AI Assistant"), L.string("say «assistant...»"))
                }
                
                SettingsCard(title: L.string("Resources"), icon: "link") {
                    HStack {
                        Text(L.string("Ollama Website")).font(.system(size: 14))
                        Spacer()
                        Button(L.string("Open")) {
                            if let url = URL(string: "https://ollama.com") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    HStack {
                        Text(L.string("Nocturne GitHub")).font(.system(size: 14))
                        Spacer()
                        Button(L.string("Open")) {
                            if let url = URL(string: "https://github.com/xcabezas/Nocturne") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
            .frame(width: 380)
            
            // Right Column: Chatbot
            VStack(alignment: .leading, spacing: 16) {
                Text(L.string("Nocturne Help Chat"))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(FlowTheme.text)
                    .padding(.top, 38)
                
                Text(L.string("Ask questions about Nocturne's features, shortcuts, setup, or troubleshooting."))
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.textMuted)
                
                // Chat conversation area
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(helpChatMessages) { msg in
                                    HStack {
                                        if msg.role == .user { Spacer() }
                                        Text(msg.text)
                                            .font(.system(size: 14))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 10)
                                            .background(
                                                msg.role == .user ? FlowTheme.accent.opacity(0.15) : FlowTheme.card,
                                                in: RoundedRectangle(cornerRadius: 12)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12)
                                                    .stroke(msg.role == .user ? FlowTheme.accent.opacity(0.3) : FlowTheme.border, lineWidth: 1)
                                            )
                                            .foregroundStyle(FlowTheme.text)
                                            .frame(maxWidth: 480, alignment: msg.role == .user ? .trailing : .leading)
                                        if msg.role != .user { Spacer() }
                                    }
                                    .id(msg.id)
                                }
                                
                                if helpChatLoading {
                                    HStack(spacing: 8) {
                                        ProgressView()
                                            .progressViewStyle(.circular)
                                            .controlSize(.small)
                                        Text(L.string("Answering")).font(.system(size: 13)).foregroundStyle(FlowTheme.textMuted)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 14)
                                }
                            }
                            .padding(16)
                        }
                        .onChange(of: helpChatMessages.count) {
                            if let last = helpChatMessages.last {
                                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                            }
                        }
                    }
                    
                    Divider().background(FlowTheme.border)
                    
                    // Input Bar
                    HStack(spacing: 8) {
                        TextField(L.string("Type your question..."), text: $helpChatInput)
                            .textFieldStyle(.plain)
                            .padding(8)
                            .background(FlowTheme.sidebar, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(FlowTheme.border, lineWidth: 1))
                            .onSubmit { sendHelpChatMessage() }
                        
                        Button {
                            sendHelpChatMessage()
                        } label: {
                            Image(systemName: "paperplane.fill")
                                .foregroundStyle(helpChatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? FlowTheme.textMuted : FlowTheme.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(helpChatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || helpChatLoading)
                    }
                    .padding(12)
                    .background(FlowTheme.card)
                }
                .background(FlowTheme.sidebar.opacity(0.3), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
                .frame(maxHeight: .infinity)
                
                // Suggested Questions
                VStack(alignment: .leading, spacing: 8) {
                    Text(L.string("Suggested Questions:")).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(FlowTheme.textMuted)
                    HStack(spacing: 8) {
                        suggestedQuestionButton(L.string("How to record hands-free?"))
                        suggestedQuestionButton(L.string("What is Literal Mode?"))
                    }
                    HStack(spacing: 8) {
                        suggestedQuestionButton(L.string("How do custom transforms work?"))
                        suggestedQuestionButton(L.string("What is the difference between Ollama and Apple Intelligence?"))
                    }
                }
                .padding(.top, 4)
                
                Button(L.string("Clear Chat")) {
                    helpChatMessages = [
                        HelpMessage(role: .assistant, text: L.string("Welcome to Nocturne Help. Ask me anything about how the app works, keyboard shortcuts, or how to configure it!"))
                    ]
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
                .foregroundStyle(.red.opacity(0.8))
            }
            .padding(.bottom, 32)
        }
        .padding(.horizontal, 32)
        .frame(maxHeight: .infinity)
    }
    
    private func suggestedQuestionButton(_ text: String) -> some View {
        Button {
            helpChatInput = L.string(text)
            sendHelpChatMessage()
        } label: {
            Text(L.string(text))
                .font(.system(size: 11))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(FlowTheme.card, in: Capsule())
                .overlay(Capsule().stroke(FlowTheme.border, lineWidth: 1))
                .foregroundStyle(FlowTheme.text)
        }
        .buttonStyle(.plain)
    }
    
    private func sendHelpChatMessage() {
        let text = helpChatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        
        helpChatInput = ""
        let userMsg = HelpMessage(role: .user, text: text)
        helpChatMessages.append(userMsg)
        
        helpChatLoading = true
        
        Task {
            do {
                let generator = settings.makeGenerator()
                let langName = settings.appLanguage.label
                let systemPrompt = DashboardView.helpChatInstructions + "\n\nCRITICAL: You MUST respond in \(langName). Always use \(langName) for your entire answer."
                
                // Construct a conversation history
                var promptText = "\(systemPrompt)\n\nConversation history:\n"
                for msg in helpChatMessages.suffix(8) {
                    let roleStr = msg.role == .user ? "User" : "Nocturne Assistant"
                    promptText += "\(roleStr): \(msg.text)\n"
                }
                promptText += "Nocturne Assistant:"
                
                let response = try await generator.run(promptText, task: .answer, contextApp: nil)
                
                DispatchQueue.main.async {
                    helpChatMessages.append(HelpMessage(role: .assistant, text: response))
                    helpChatLoading = false
                }
            } catch {
                DispatchQueue.main.async {
                    helpChatMessages.append(HelpMessage(role: .assistant, text: "\(L.string("Failed to get response:")) \(error.localizedDescription)"))
                    helpChatLoading = false
                }
            }
        }
    }
    
    static let helpChatInstructions = """
    You are 'Nocturne AI Assistant', the dedicated help desk chatbot inside the Nocturne macOS app.
    Your objective is to help the user understand, configure, and use Nocturne.
    
    NOCTURNE MANUAL & KNOWLEDGE BASE:
    - **Nocturne** is a 100% local, private dictation app for macOS. No voice recordings or text are sent to the cloud.
    - **How to Dictate**:
      - Press and hold the Trigger Key (Fn by default, but customizable in Settings) to speak. Release to insert the text immediately.
      - Press **Fn + Space** (or Trigger Key + Space) to start recording hands-free. Press it again to stop.
    - **Literal Mode**: Hold **Shift** while recording to bypass text cleanup and insert the literal transcription.
    - **Text Cleanup**: The app automatically corrects grammar, removes filler words ("um", "uh", "o sea", "vale") in three modes: Off, Rules (removes filler words only), or AI (uses Apple Intelligence / local LLM for smart grammatical cleanup).
    - **AI Assistant Command**: Dictate any text starting with "asistente..." or "oye ia..." to make a question or command. The app will insert the AI response directly into your active cursor!
    - **Text Transforms**:
      - Select any text in any macOS app and press **⌥ + 1** (Option + 1) for "Polish" (polishes text, fixes grammar).
      - Select any text and press **⌥ + 2** (Option + 2) for "Prompt Engineer" (rewrites ideas into clear prompts).
      - You can create Custom Transforms in the "Transforms" tab in the Dashboard.
    - **Custom Snippets**: In the "Snippets" tab, create shorthand voice triggers (e.g. say "my email" to write "you@example.com").
    - **Custom Dictionary**: In the "Dictionary" tab, add rules (e.g., "jon" -> "John") to fix transcription spelling errors.
    - **AI Engines**:
      - Apple Intelligence: Built-in macOS LLM. Cero downloads, very fast.
      - Ollama: Local LLM running on 127.0.0.1:11434. Requires Ollama installed. Recommended models: Llama 3.2 (3B), Qwen 2.5 (3B), Qwen 2.5 (0.5B).
    
    CRITICAL INSTRUCTIONS:
    - Answer only questions related to Nocturne. If the user asks about unrelated topics, politely redirect them to Nocturne topics.
    - Keep answers concise, clear, and helpful for non-technical users.
    - Respond in the user's language (Spanish or English).
    """

    // MARK: - Helpers
    private func shortcutRow(_ name: String, _ keys: String) -> some View {
        HStack {
            Text(name).font(.system(size: 15, weight: .medium)).foregroundStyle(FlowTheme.text)
            Spacer()
            Text(keys).font(.system(size: 11, weight: .bold, design: .monospaced)).padding(.horizontal, 8).padding(.vertical, 4).background(FlowTheme.sidebar, in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(.vertical, 4)
    }

    private func appIcon(for bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func addAppProfile() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { appProfiles.add(appAt: url) }
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func formatWordCount(_ count: Int) -> String {
        if count >= 1000 { return String(format: "%.1fK", Double(count) / 1000.0) }
        return "\(count)"
    }

    private var groupedRecords: [(title: String, records: [DictationRecord])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: filteredRecords) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { day in
            let title: String
            if calendar.isDateInToday(day) { title = L.string("Today") }
            else if calendar.isDateInYesterday(day) { title = L.string("Yesterday") }
            else { title = day.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
            return (title, groups[day] ?? [])
        }
    }

    private var filteredRecords: [DictationRecord] {
        history.records.filter { record in
            switch filter {
            case .all: break
            case .dictation: if record.mode.isAI { return false }
            case .aiOnly: if !record.mode.isAI { return false }
            }
            guard !search.isEmpty else { return true }
            return record.final.localizedCaseInsensitiveContains(search) || record.raw.localizedCaseInsensitiveContains(search) || (record.app ?? "").localizedCaseInsensitiveContains(search)
        }
    }

    private var totalWords: Int { history.records.reduce(0) { $0 + $1.final.split(separator: " ").count } }
    private var totalFixesCount: Int { history.records.filter { $0.raw != $0.final }.count }
    private var avgWPM: Int {
        let validRecords = history.records.filter { $0.durationSeconds != nil && $0.durationSeconds! > 0 }
        guard !validRecords.isEmpty else { return 141 }
        let totalWordsCount = validRecords.reduce(0) { $0 + $1.final.split(separator: " ").count }
        let totalDuration = validRecords.reduce(0.0) { $0 + $1.durationSeconds! }
        return Int((Double(totalWordsCount) / totalDuration) * 60)
    }
    private var dayStreak: Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let dates = Set(history.records.map { calendar.startOfDay(for: $0.date) })
        var current = today
        var streak = 0
        if !dates.contains(today) {
            let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
            if dates.contains(yesterday) { current = yesterday } else { return 0 }
        }
        while dates.contains(current) {
            streak += 1
            current = calendar.date(byAdding: .day, value: -1, to: current)!
        }
        return streak
    }
    private var uniqueAppsCount: Int { Set(history.records.compactMap { $0.app }).count }
    private var longestStreak: Int {
        let calendar = Calendar.current
        let dates = Set(history.records.map { calendar.startOfDay(for: $0.date) })
        guard !dates.isEmpty else { return 0 }
        let sortedDates = dates.sorted(by: <)
        var maxStreak = 0
        var currentStreak = 0
        var prevDate: Date? = nil
        for date in sortedDates {
            if let prev = prevDate {
                let diff = calendar.dateComponents([.day], from: prev, to: date).day ?? 0
                if diff == 1 { currentStreak += 1 } else if diff > 1 { maxStreak = max(maxStreak, currentStreak); currentStreak = 1 }
            } else { currentStreak = 1 }
            prevDate = date
        }
        return max(maxStreak, currentStreak)
    }
    private func taglineForWords(_ count: Int) -> String {
        if count == 0 { return L.string("Start dictating to write your story.") }
        if count < 500 { return L.string("You've written the equivalent of a long email!") }
        if count < 2000 { return L.string("You've written the equivalent of a short article!") }
        if count < 10000 { return L.string("You've written the equivalent of 5 blog chapters!") }
        return L.string("You've dictated a whole short film!")
    }
}

// MARK: - Subcomponents

struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content
    init(title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(FlowTheme.text)
                    .frame(width: 40, height: 40)
                    .background(FlowTheme.sidebar, in: Circle())
                Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(FlowTheme.text)
            }
            VStack(alignment: .leading, spacing: 16) { content }
        }
        .padding(32)
        .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
    }
}

struct CircularProgressRing: View {
    @ObservedObject private var settings = SettingsStore.shared
    let value: Double
    let label: String
    var body: some View {
        ZStack {
            Circle()
                .stroke(FlowTheme.sidebar, lineWidth: 6)
            Circle()
                .trim(from: 0.0, to: value)
                .stroke(
                    LinearGradient(colors: [FlowTheme.accent, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(label)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(FlowTheme.text)
                Text(L.string("WPM"))
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FlowTheme.textMuted)
            }
        }
        .frame(width: 64, height: 64)
    }
}

struct DesktopUsageBarChart: View {
    @ObservedObject private var settings = SettingsStore.shared
    let records: [DictationRecord]
    
    var body: some View {
        let appCounts: [(app: String, count: Int)] = {
            var counts: [String: Int] = [:]
            for record in records { counts[record.app ?? "Other", default: 0] += 1 }
            return counts.sorted { $0.value > $1.value }.prefix(5).map { (app: $0.key, count: $0.value) }
        }()
        
        VStack(alignment: .leading, spacing: 12) {
            if appCounts.isEmpty {
                Text(L.string("No app data yet"))
                    .font(.system(size: 14))
                    .foregroundStyle(FlowTheme.textMuted)
                    .frame(height: 120)
            } else {
                Chart {
                    ForEach(appCounts, id: \.app) { item in
                        BarMark(
                            x: .value("Count", item.count),
                            y: .value("App", item.app)
                        )
                        .foregroundStyle(by: .value("App", item.app))
                        .cornerRadius(6)
                    }
                }
                .chartLegend(.hidden)
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks { value in
                        AxisValueLabel()
                            .foregroundStyle(FlowTheme.text)
                            .font(.system(size: 13, weight: .medium))
                    }
                }
                .frame(height: 140)
            }
        }
    }
}

struct ActivityCalendarView: View {
    @ObservedObject private var settings = SettingsStore.shared
    let records: [DictationRecord]
    var body: some View {
        let calendar = Calendar.current
        let today = Date()
        let totalDays = 18 * 7
        let startDate = calendar.date(byAdding: .day, value: -totalDays + 1, to: today) ?? today
        let days = (0..<totalDays).map { offset -> Date in calendar.date(byAdding: .day, value: offset, to: startDate) ?? startDate }
        let dictationCounts: [Date: Int] = {
            var counts: [Date: Int] = [:]
            for record in records { counts[calendar.startOfDay(for: record.date), default: 0] += 1 }
            return counts
        }()
        VStack(alignment: .leading, spacing: 6) {
            LazyHGrid(rows: Array(repeating: GridItem(.fixed(12), spacing: 4), count: 7), spacing: 4) {
                ForEach(days, id: \.self) { date in
                    let count = dictationCounts[calendar.startOfDay(for: date)] ?? 0
                    RoundedRectangle(cornerRadius: 3).fill(colorForCount(count)).frame(width: 12, height: 12).help("\(count) dictations")
                }
            }
            HStack(spacing: 6) {
                Text(L.string("Less")).font(.system(size: 10)).foregroundStyle(FlowTheme.textMuted)
                RoundedRectangle(cornerRadius: 2).fill(FlowTheme.sidebar).frame(width: 10, height: 10)
                RoundedRectangle(cornerRadius: 2).fill(FlowTheme.accent.opacity(0.3)).frame(width: 10, height: 10)
                RoundedRectangle(cornerRadius: 2).fill(FlowTheme.accent.opacity(0.6)).frame(width: 10, height: 10)
                RoundedRectangle(cornerRadius: 2).fill(FlowTheme.accent).frame(width: 10, height: 10)
                Text(L.string("More")).font(.system(size: 10)).foregroundStyle(FlowTheme.textMuted)
            }.padding(.top, 8)
        }
    }
    private func colorForCount(_ count: Int) -> Color {
        if count == 0 { return FlowTheme.sidebar }
        if count <= 2 { return FlowTheme.accent.opacity(0.3) }
        if count <= 5 { return FlowTheme.accent.opacity(0.6) }
        return FlowTheme.accent
    }
}

struct TransformGridCard: View {
    let title: String
    let desc: String
    let shortcut: String
    let icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: icon).font(.system(size: 24)).foregroundStyle(FlowTheme.text)
                Spacer()
                Text(shortcut).font(.system(size: 11, weight: .bold, design: .monospaced)).padding(.horizontal, 8).padding(.vertical, 4).background(FlowTheme.sidebar, in: RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(FlowTheme.text)
                Text(desc).font(.system(size: 14)).foregroundStyle(FlowTheme.textMuted).lineLimit(3)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
        .background(FlowTheme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(FlowTheme.border, lineWidth: 1))
    }
}

private struct HistoryItemRow: View {
    @ObservedObject private var settings = SettingsStore.shared
    let record: DictationRecord
    let onDelete: () -> Void
    @State private var expanded = false
    @State private var copied = false
    var timeString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: record.date)
    }
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            Text(timeString).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(FlowTheme.textMuted).frame(width: 70, alignment: .leading).padding(.top, 4)
            VStack(alignment: .leading, spacing: 6) {
                if record.mode.isAI {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "person.fill").font(.system(size: 12)).foregroundStyle(FlowTheme.textMuted).padding(.top, 2)
                            Text(record.raw).font(.system(size: 15)).foregroundStyle(FlowTheme.textMuted)
                        }
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(FlowTheme.accent).padding(.top, 2)
                            Text(record.final).font(.system(size: 15, weight: .medium)).foregroundStyle(FlowTheme.text)
                        }
                    }
                    .padding(16)
                    .background(FlowTheme.sidebar, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Text(record.final).font(.system(size: 15)).foregroundStyle(FlowTheme.text)
                    if expanded && record.raw != record.final { Text("\(L.string("Raw: "))\(record.raw)").font(.system(size: 12)).foregroundStyle(FlowTheme.textMuted) }
                }
            }
            Spacer()
            HStack(spacing: 12) {
                Button { copyToClipboard(record.final) } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").foregroundStyle(copied ? .green : FlowTheme.textMuted) }.buttonStyle(.plain)
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash").foregroundStyle(FlowTheme.border) }.buttonStyle(.plain)
            }.opacity(0.8).padding(.top, 2)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { expanded.toggle() }
    }
    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation { copied = false } }
    }
}
