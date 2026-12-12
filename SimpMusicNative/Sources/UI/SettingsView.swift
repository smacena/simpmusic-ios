import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var effects: AudioEffects
    @EnvironmentObject private var player: PlayerEngine
    @State private var normalize = PlayerEngine.shared.normalizeVolume
    @State private var crossfade = PlayerEngine.shared.crossfadeEnabled
    @State private var skipSilence = PlayerEngine.shared.skipSilence
    @State private var sponsorBlock = SponsorBlock.enabled
    @AppStorage("download.liked") private var downloadLiked = false
    @AppStorage("notify.blog") private var blogNotify = true
    @AppStorage("smart.enabled") private var smartDownloads = false
    @AppStorage("proxy.enabled") private var proxyOn = false
    @AppStorage("proxy.type") private var proxyType = "http"
    @AppStorage("proxy.host") private var proxyHost = ""
    @AppStorage("proxy.port") private var proxyPort = 8080
    @AppStorage("proxy.user") private var proxyUser = ""
    @AppStorage("proxy.pass") private var proxyPass = ""
    @AppStorage("smart.count") private var smartCount = 20
    @AppStorage("eightd.enabled") private var eightD = false
    @AppStorage("content.country") private var contentCountry = ""
    @AppStorage("content.language") private var contentLanguage = ""
    @AppStorage("content.explicit") private var explicitAllowed = true
    @AppStorage("video.auto") private var videoAuto = false
    @AppStorage("radio.audioOnly") private var radioAudioOnly = false
    @AppStorage("history.google") private var historyGoogle = false
    @AppStorage("likes.merge") private var mergeLikes = false
    @AppStorage("playlists.offline") private var playlistsOffline = true
    @AppStorage("player.saveModes") private var saveModes = true
    @AppStorage("history.tracking") private var historyTracking = true
    @State private var confirmClearHistory = false
    @AppStorage("lyrics.translateLang") private var translateLang = ""
    @AppStorage("backup.auto") private var autoBackup = false
    @AppStorage("backup.days") private var backupDays = 7
    @AppStorage("backup.keep") private var backupKeep = 5
    @State private var sbCategories = Set(SponsorBlock.categories)
    @AppStorage("eightd.direction") private var eightDDirection = 1.0
    @AppStorage("eightd.period") private var eightDPeriod = 10.0
    @State private var crossfadeSeconds = PlayerEngine.shared.crossfadeSeconds
    @ObservedObject private var account = Account.shared
    @State private var showLogin = false
    @State private var showSync = false
    @State private var backupURL: URL?
    @State private var importing = false
    @State private var message: String?
    @State private var romanize = Romanizer.enabled
    @State private var translate = LyricsStore.translateEnabled
    @State private var lyricsSource = LyricsSource.preferred
    @AppStorage("lyrics.style") private var lyricsStyle = "classic"
    @AppStorage("quality.audio") private var audioQuality = "high"
    @AppStorage("player.style") private var playerStyle = "classic"
    @AppStorage("theme.accent") private var accent = "seed"
    @AppStorage("quality.video") private var videoQuality = 720
    @AppStorage("lyrics.offsetMs") private var lyricsOffset = 0
    @AppStorage("lyrics.helpBuild") private var helpBuild = false
    @AppStorage("lyrics.contributorName") private var contributorName = ""
    @AppStorage("lyrics.contributorEmail") private var contributorEmail = ""
    @State private var editContributor: String?
    @State private var contributorField = ""
    @AppStorage("ai.provider") private var aiProvider = AIService.Provider.gemini.rawValue
    @AppStorage("ai.apiKey") private var aiKey = ""
    @AppStorage("ai.modelId") private var aiModel = ""
    @AppStorage("ai.baseUrl") private var aiBaseUrl = ""
    @AppStorage("ai.headers") private var aiHeaders = ""
    @AppStorage("ai.translate") private var aiTranslate = false
    @State private var editAI: String?
    @State private var aiField = ""
    @State private var aiFieldError: String?

    private func aiRow(_ title: String, _ subtitle: String, key: String) -> some View {
        Button {
            aiField = key == "url" ? aiBaseUrl : key == "headers" ? aiHeaders : ""
            editAI = key
        } label: {
            VStack(alignment: .leading) {
                Text(title).foregroundStyle(Color.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var aiTitle: String {
        switch editAI {
        case "key": "Sua Chave de API de IA"
        case "model": "ID de modelo de IA personalizado"
        case "url": "URL base personalizada"
        default: "Cabeçalhos personalizados (JSON)"
        }
    }

    private var aiMessage: String {
        switch editAI {
        case "model": "Insira o exato ID do seu provedor de IA, por favor."
        case "url": "Insira a URL base de uma API compatível com OpenAI (ex.: \(AIService.defaultCustomBaseUrl))"
        case "headers": "Insira os cabeçalhos em JSON:\n{\"key1\":\"value1\",\"key2\":\"value2\"}"
        default: ""
        }
    }

    /// The same checks as the original's verifyCodeBlock for each field.
    private func saveAI() {
        let value = aiField.trimmingCharacters(in: .whitespacesAndNewlines)
        switch editAI {
        case "key":
            guard !value.isEmpty else { aiFieldError = "Chave de API inválida"; return }
            aiKey = value
        case "model":
            guard !value.isEmpty, !value.contains(" ") else { aiFieldError = "Inválido"; return }
            aiModel = value
        case "url":
            guard value.isEmpty || value.hasPrefix("http") else { aiFieldError = "Formato de URL inválido"; return }
            aiBaseUrl = value
        default:
            guard value.isEmpty || (value.hasPrefix("{") && value.hasSuffix("}")) else { aiFieldError = "Formato JSON inválido"; return }
            aiHeaders = value
        }
    }

    var body: some View {
        Form {
            Section("Conta do YouTube") {
                if account.isSignedIn {
                    Label("Conectado", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Sair da conta", role: .destructive) { account.signOut() }
                }
                Button("Sincronizar login (Android / computador)") { showSync = true }
                if !account.isSignedIn {
                    Button("Entrar com Google") { showLogin = true }
                    Text("Opcional. Personaliza o início e mostra suas músicas curtidas. A senha é digitada só na página do Google.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Backup") {
                Button("Criar backup") {
                    do { backupURL = try Backup.export() } catch { message = "Falha ao criar o backup." }
                }
                if let backupURL {
                    ShareLink(item: backupURL) { Label("Compartilhar backup", systemImage: "square.and.arrow.up") }
                }
                Button("Restaurar backup") { importing = true }
                Toggle("Backup automático", isOn: $autoBackup)
                if autoBackup {
                    Stepper("A cada \(backupDays) dia(s)", value: $backupDays, in: 1 ... 30)
                    Stepper("Manter os \(backupKeep) mais recentes", value: $backupKeep, in: 1 ... 30)
                    LabeledContent("Último backup", value: Backup.lastBackup.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Nunca")
                }
            }
            Section("Aparência") {
                Picker("Estilo do player", selection: $playerStyle) {
                    Text("Classic").tag("classic")
                    Text("M3 Expressive").tag("expressive")
                    Text("Apple Music").tag("apple")
                    Text("SoundCloud").tag("soundcloud")
                }
                Picker("Cor de destaque", selection: $accent) {
                    ForEach(Theme.accents, id: \.key) { Text($0.name).tag($0.key) }
                }
                Text("A cor de destaque vale depois de reabrir o app.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Conteúdo") {
                Picker("País do conteúdo", selection: $contentCountry) {
                    Text("Do sistema").tag("")
                    ForEach(["BR", "PT", "US", "GB", "ES", "MX", "AR", "FR", "DE", "IT", "JP", "KR", "IN"], id: \.self) { code in
                        Text(Locale.current.localizedString(forRegionCode: code) ?? code).tag(code)
                    }
                }
                Picker("Idioma do conteúdo", selection: $contentLanguage) {
                    Text("Do sistema").tag("")
                    ForEach(["pt", "en", "es", "fr", "de", "it", "ja", "ko"], id: \.self) { code in
                        Text(Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
                    }
                }
                Text("País e idioma valem a partir da próxima abertura do app.").font(.caption).foregroundStyle(.secondary)
                Toggle("Mostrar conteúdo explícito", isOn: $explicitAllowed)
                Toggle("Tocar o vídeo quando a faixa for videoclipe", isOn: $videoAuto)
                Toggle("Rádio só com áudio (sem videoclipes)", isOn: $radioAudioOnly)
                Toggle("Guardar playlists e álbuns abertos para ver offline", isOn: $playlistsOffline)
                Toggle("Salvar aleatório e repetir", isOn: $saveModes)
                if account.isSignedIn {
                    Toggle("Enviar histórico ao YouTube (melhora as recomendações)", isOn: $historyGoogle)
                    Toggle("Juntar curtidas locais e do YouTube", isOn: $mergeLikes)
                }
            }
            Section("Histórico de escuta") {
                Toggle("Registrar o que ouço (só neste aparelho)", isOn: $historyTracking)
                Button("Limpar histórico", role: .destructive) { confirmClearHistory = true }
                    .confirmationDialog("Apagar todo o histórico de escuta?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
                        Button("Apagar", role: .destructive) { Library.shared.clearHistory() }
                    }
            }
            Section("Proxy") {
                Toggle("Usar proxy", isOn: $proxyOn).onChange(of: proxyOn) { _, _ in Net.reset() }
                if proxyOn {
                    Picker("Tipo", selection: $proxyType) { Text("HTTP").tag("http"); Text("SOCKS5").tag("socks") }
                    TextField("Servidor", text: $proxyHost).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Porta", value: $proxyPort, format: .number.grouping(.never)).keyboardType(.numberPad)
                    TextField("Usuário (opcional)", text: $proxyUser).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Senha (opcional)", text: $proxyPass)
                    Button("Aplicar") { Net.reset() }
                    Text("Vale para dados, letras, downloads e capas. O som em streaming usa a rede do sistema; reabra o app para tudo passar pelo proxy.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Qualidade") {
                Picker("Áudio", selection: $audioQuality) {
                    Text("Alta (AAC 128 kbps)").tag("high")
                    Text("Economia (AAC 48 kbps)").tag("low")
                }
                Picker("Vídeo", selection: $videoQuality) {
                    ForEach([360, 480, 720, 1080], id: \.self) { Text("\($0)p").tag($0) }
                }
            }
            Section("Áudio") {
                Toggle("Normalizar volume", isOn: $normalize)
                    .onChange(of: normalize) { _, value in player.normalizeVolume = value }
                Toggle("Pular trechos patrocinados (SponsorBlock)", isOn: $sponsorBlock)
                    .onChange(of: sponsorBlock) { _, value in SponsorBlock.enabled = value }
                if sponsorBlock {
                    ForEach(SponsorBlock.allCategories, id: \.key) { category in
                        Toggle("  \(category.name)", isOn: Binding(
                            get: { sbCategories.contains(category.key) },
                            set: { on in
                                if on { sbCategories.insert(category.key) } else { sbCategories.remove(category.key) }
                                SponsorBlock.categories = SponsorBlock.allCategories.map(\.key).filter { sbCategories.contains($0) }
                            }
                        ))
                        .font(Theme.poppins(14))
                    }
                }
                Toggle("Baixar músicas curtidas automaticamente", isOn: $downloadLiked)
                Toggle("Downloads inteligentes", isOn: $smartDownloads)
                    .onChange(of: smartDownloads) { _, on in if on { SmartDownloads.runIfDue(force: true) } }
                if smartDownloads {
                    Stepper("Manter as \(smartCount) mais ouvidas", value: $smartCount, in: 5 ... 200, step: 5)
                    Text(Library.trackingEnabled ? "Baixa sozinho, uma vez por dia, o que você mais ouviu nos últimos 30 dias." : "Precisa do histórico de escuta ligado.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Pular silêncio", isOn: $skipSilence)
                    .onChange(of: skipSilence) { _, value in player.skipSilence = value }
                Toggle("Crossfade", isOn: $crossfade)
                    .onChange(of: crossfade) { _, value in player.crossfadeEnabled = value }
                if crossfade {
                    Stepper("Duração: \(Int(crossfadeSeconds)) s", value: $crossfadeSeconds, in: 1 ... 12)
                        .onChange(of: crossfadeSeconds) { _, value in player.crossfadeSeconds = value }
                }
            }
            Section("Letras") {
                Toggle("Romanizar japonês, chinês e coreano", isOn: $romanize)
                    .onChange(of: romanize) { _, value in Romanizer.enabled = value }
                Toggle("Mostrar tradução da comunidade", isOn: $translate)
                    .onChange(of: translate) { _, value in LyricsStore.translateEnabled = value }
                if translate {
                    Picker("Idioma da tradução", selection: $translateLang) {
                        Text("Do sistema").tag("")
                        ForEach(["pt", "en", "es", "fr", "de", "it", "ja", "ko", "zh", "vi"], id: \.self) { code in
                            Text(Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
                        }
                    }
                    .onChange(of: translateLang) { _, _ in LyricsStore.shared.reload(for: player.current, duration: player.duration) }
                }
                Picker("Fonte preferida", selection: $lyricsSource) {
                    ForEach(LyricsSource.allCases) { Text($0.rawValue).tag($0) }
                }
                .onChange(of: lyricsSource) { _, value in
                    LyricsSource.preferred = value
                    LyricsStore.shared.reload(for: player.current, duration: player.duration)
                }
                Picker("Estilo", selection: $lyricsStyle) {
                    Text("Classic").tag("classic")
                    Text("Apple Music").tag("apple")
                }
                Stepper("Atraso: \(lyricsOffset) ms", value: $lyricsOffset, in: -3000 ... 3000, step: 100)
                Text("Use o atraso se a letra adiantar no fone Bluetooth.").font(.caption).foregroundStyle(.secondary)
                Toggle(isOn: $helpBuild) {
                    VStack(alignment: .leading) {
                        Text("Ajude o SimpMusic Letras a construir o banco de dados de letras")
                        Text("Envie suas letras salvas para o banco de dados do SimpMusic Letras").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button { contributorField = ""; editContributor = "name" } label: {
                    VStack(alignment: .leading) {
                        Text("Nome do colaborador").foregroundStyle(helpBuild ? Color.primary : .secondary)
                        Text(contributorName.isEmpty ? "Anônimo" : contributorName).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!helpBuild)
                Button { contributorField = ""; editContributor = "email" } label: {
                    VStack(alignment: .leading) {
                        Text("E-mail do colaborador").foregroundStyle(helpBuild ? Color.primary : .secondary)
                        Text(contributorEmail.isEmpty ? "Anônimo" : contributorEmail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!helpBuild)
            }
            .alert(editContributor == "email" ? "E-mail do colaborador" : "Nome do colaborador",
                   isPresented: Binding(get: { editContributor != nil }, set: { if !$0 { editContributor = nil } })) {
                TextField(editContributor == "email" ? "E-mail do colaborador" : "Nome do colaborador", text: $contributorField)
                    .textInputAutocapitalization(editContributor == "email" ? .never : .words)
                    .keyboardType(editContributor == "email" ? .emailAddress : .default)
                Button("Cancelar", role: .cancel) {}
                Button("Definir") {
                    // An e-mail must carry an "@"; an empty field means anonymous.
                    if editContributor == "email" {
                        if contributorField.isEmpty || contributorField.contains("@") { contributorEmail = contributorField }
                    } else {
                        contributorName = contributorField
                    }
                }
            }
            Section("IA") {
                Picker("Provedor de IA", selection: $aiProvider) {
                    ForEach(AIService.Provider.allCases) { Text($0.title).tag($0.rawValue) }
                }
                aiRow("Sua Chave de API de IA", aiKey.isEmpty ? "N/A" : "XXXXXXXXXX", key: "key")
                aiRow("ID de modelo de IA personalizado", aiModel.isEmpty ? "Os modelos padrão são \"gemini-2.0-flash\" e \"gpt-4o\"" : aiModel, key: "model")
                // Only for an OpenAI-compatible server.
                if aiProvider == AIService.Provider.custom.rawValue {
                    aiRow("URL base personalizada", aiBaseUrl.isEmpty ? AIService.defaultCustomBaseUrl : aiBaseUrl, key: "url")
                    aiRow("Cabeçalhos personalizados", aiHeaders.isEmpty ? "Não definido" : "Configurado", key: "headers")
                }
                Toggle(isOn: $aiTranslate) {
                    VStack(alignment: .leading) {
                        Text("Usar Tradução de Letras com IA")
                        Text("Traduz as letras com IA quando não há tradução da comunidade").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(aiKey.isEmpty)
            }
            .alert(aiTitle, isPresented: Binding(get: { editAI != nil }, set: { if !$0 { editAI = nil } })) {
                TextField(aiTitle, text: $aiField).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Cancelar", role: .cancel) {}
                Button("Definir") { saveAI() }
            } message: { Text(aiMessage) }
            .alert("Inválido", isPresented: Binding(get: { aiFieldError != nil }, set: { if !$0 { aiFieldError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(aiFieldError ?? "") }
            Section("Equalizador") {
                Toggle("Ativado", isOn: $effects.eqEnabled)
                NavigationLink {
                    AutoEqView()
                } label: {
                    LabeledContent("Perfil do fone (AutoEq)", value: UserDefaults.standard.string(forKey: "eq.autoeqName") ?? "Nenhum")
                }
                if effects.eqEnabled {
                    Picker("Predefinição", selection: Binding(
                        get: { AudioEffects.presets.firstIndex { $0.gains == effects.gains } ?? -1 },
                        set: { if AudioEffects.presets.indices.contains($0) { effects.gains = AudioEffects.presets[$0].gains } }
                    )) {
                        Text("Personalizado").tag(-1)
                        ForEach(AudioEffects.presets.indices, id: \.self) { Text(AudioEffects.presets[$0].name).tag($0) }
                    }
                    ForEach(0 ..< 10, id: \.self) { band in
                        HStack {
                            Text(AudioEffects.bandLabels[band]).font(.caption.monospacedDigit()).frame(width: 34, alignment: .leading)
                            Slider(value: Binding(get: { effects.gains[band] }, set: { effects.gains[band] = $0.rounded() }), in: -12 ... 12)
                            Text("\(Int(effects.gains[band]))").font(.caption.monospacedDigit()).frame(width: 28)
                        }
                    }
                }
            }
            Section("Áudio 8D") {
                Toggle("Ativado", isOn: $eightD).onChange(of: eightD) { _, _ in PlayerEngine.applyEightD() }
                if eightD {
                    Picker("Direção", selection: $eightDDirection) {
                        Text("Esquerda → direita").tag(1.0)
                        Text("Direita → esquerda").tag(-1.0)
                    }
                    .onChange(of: eightDDirection) { _, _ in PlayerEngine.applyEightD() }
                    Stepper("Uma volta a cada \(eightDPeriod, specifier: "%.1f") s", value: $eightDPeriod, in: 3 ... 30, step: 0.5)
                        .onChange(of: eightDPeriod) { _, _ in PlayerEngine.applyEightD() }
                    Text("Melhor com fones de ouvido.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Reverb") {
                Toggle("Ativado", isOn: $effects.reverbEnabled)
                if effects.reverbEnabled {
                    Picker("Ambiente", selection: $effects.reverbPreset) {
                        ForEach(ReverbPreset.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    LabeledSlider(title: "Mistura", value: $effects.reverbMix, range: 0 ... 1, unit: "")
                }
            }
            Section("Eco (Delay)") {
                Toggle("Ativado", isOn: $effects.delayEnabled)
                if effects.delayEnabled {
                    LabeledSlider(title: "Tempo", value: $effects.delayTimeMs, range: 50 ... 1000, unit: "ms")
                    LabeledSlider(title: "Repetição", value: $effects.delayFeedback, range: 0 ... 0.9, unit: "")
                    LabeledSlider(title: "Mistura", value: $effects.delayMix, range: 0 ... 1, unit: "")
                }
            }
            Section("Sobre") {
                NavigationLink("Sobre o app") { AboutView() }
                Toggle("Avisos de novas postagens do blog", isOn: $blogNotify)
            }
            Section("Opções de desenvolvedor") {
                NavigationLink { AppLogView() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Log do app")
                        Text("Ver, filtrar e exportar o log do app").font(Theme.bodySmall).foregroundStyle(Theme.body)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        // SimpMusic's settings look: near-black page, translucent rounded groups, Poppins
        // throughout, group titles in sentence case.
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .font(Theme.poppins(15))
        .textCase(nil)
        .tint(Theme.seed)
        .navigationTitle("Ajustes")
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: $showSync) { LoginSyncView().preferredColorScheme(.dark) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case let .success(url) = result else { return }
            do {
                try Backup.restore(from: url)
                message = "Backup restaurado. Reabra o app para aplicar os ajustes de áudio."
            } catch { message = "Arquivo de backup inválido." }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String

    var body: some View {
        VStack(alignment: .leading) {
            Text("\(title): \(unit == "ms" ? "\(Int(value)) ms" : String(format: "%.2f", value))").font(.caption)
            Slider(value: $value, in: range)
        }
    }
}
