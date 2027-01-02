import AVFoundation
import SwiftUI
import UIKit
import WebKit

// Muse Browser iOS 1.20.17 — SwiftUI + WKWebView (WebKit, regra da Apple:
// nenhum outro motor é permitido no iPhone; sem extensões do Chrome).
//
// 1.20.14 aplica a análise de código/layout da 1.20.13: erro de navegação
// por guia, fechar guia sem herdar URL/erro, acesso seguro à guia ativa,
// POST sem reload programático, corrida do bloqueador corrigida, tela
// inicial nativa em SwiftUI (sem `https://inicio.muse/` no histórico),
// reload só na guia ativa ao ligar/desligar o bloqueador, modo seguro sem
// falso positivo ao ir para segundo plano, URL com acento, salvar fora da
// thread principal, inset inferior, teclado/paisagem enxutos, progresso e
// estado voltar/avançar via KVO e ações nas folhas de guias/listas.
//
// 1.20.15: sem mudança de comportamento. Rebuild limpo após o erro
// AltServer.ServerError 2005 no AltStore — diagnóstico: IPA e
// Info.plist da 1.20.14 íntegros e idênticos em estrutura aos da
// 1.20.13 (só versão/binário mudam); o 2005 é o AltServer antigo
// recebendo HTML da Apple no login do Apple ID e tentando ler como
// plist ("data couldn't be read..."). Correção é atualizar o
// AltServer no PC (ou instalar pelo iLoader, que já funcionou).
//
// 1.20.16: barra inferior não cobre mais o rodapé da página (inset
// inferior maior + safe-area própria do WebView, para rodapé fixo do
// site subir acima das cápsulas) e microfone/câmera de site com
// permissão explícita (pedido do sistema via AVCaptureDevice e
// concessão ao WebKit), em vez de só `.prompt`.
//
// 1.20.17: opção no menu ⋮ para desligar o Liquid Glass (pedido do
// Leandro). Desligado, cápsulas, atalhos da tela inicial, aviso de
// erro e cartões de guia usam fundo sólido opaco e legível em vez
// do material translúcido; a escolha fica salva entre aberturas.

@main
struct MuseBrowserApp: App {
    var body: some Scene {
        WindowGroup { BrowserView() }
    }
}

extension View {
    /// Fundo Liquid Glass (material translúcido) ou sólido opaco,
    /// conforme a opção do menu. Sólido é para quem prefere leitura
    /// sem transparência sobre a página.
    @ViewBuilder
    func glassOrSolid<S: Shape>(enabled: Bool, solid: Color,
                                in shape: S) -> some View {
        if enabled {
            background(.ultraThinMaterial, in: shape)
        } else {
            background(solid, in: shape)
        }
    }
}

struct Tab: Identifiable {
    let id = UUID()
    var url: URL?
    var title: String = "Nova guia"
    var isIncognito: Bool = false
    /// Erro de navegação DESTA guia (antes era global e vazava para a
    /// guia seguinte ao trocar/fechar guia).
    var navigationError: String?
    /// Último endereço tentado nesta guia, para "Tentar de novo".
    var lastAttempt: URL?
}

struct SavedPage: Identifiable, Codable {
    var id = UUID()
    var title: String
    var url: String
}

struct DownloadRecord: Identifiable, Codable {
    var id = UUID()
    var name: String
    var url: String
    var done: Bool = false
    var failed: Bool = false
}

/// Barra inteligente: decide se o texto digitado é endereço ou pesquisa.
///
/// Endereço de rede local (IP, `localhost`, `*.local`, nome com porta)
/// vira `http://` — roteador e aparelhos da rede não têm HTTPS, e forçar
/// `https://10.0.0.1` fazia a navegação falhar em silêncio na tela
/// inicial (bug relatado em vídeo na 1.20.12). O `Info.plist` libera
/// esse HTTP só na rede local (`NSAllowsLocalNetworking`); site público
/// continua exigindo HTTPS pelo ATS.
enum AddressBar {
    static func resolve(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            if let url = makeURL(text), url.host != nil { return url }
            return searchURL(text)
        }
        // Texto com espaço é pesquisa, nunca endereço.
        if text.contains(where: { $0.isWhitespace }) { return searchURL(text) }
        let bare = text.hasPrefix("//") ? String(text.dropFirst(2)) : text
        guard let host = hostPart(of: bare), isPlausibleHost(host.name) else {
            return searchURL(text)
        }
        let name = host.name.lowercased()
        let hasPortOrPath = host.hasPort || bare.contains("/")
        let isLocal = isIPv4(name) || host.isIPv6Literal
            || name == "localhost"
            || [".local", ".lan", ".home", ".internal", ".intranet",
                ".localdomain"].contains(where: { name.hasSuffix($0) })
            || (!name.contains(".") && hasPortOrPath)
        if isLocal {
            return makeURL("http://" + normalized(bare, host: host)) ?? searchURL(text)
        }
        if name.contains(".") {
            return makeURL("https://" + bare) ?? searchURL(text)
        }
        // Palavra única sem ponto/porta/caminho: pesquisa.
        return searchURL(text)
    }

    /// `URL(string:)` retorna nil com acento/caractere especial
    /// (ex.: `ação.com.br`): tenta percent-encoded antes de desistir,
    /// para nunca falhar em silêncio sem navegar nem pesquisar.
    private static func makeURL(_ string: String) -> URL? {
        if let url = URL(string: string) { return url }
        guard let encoded = string.addingPercentEncoding(
            withAllowedCharacters: .urlFragmentAllowed) else { return nil }
        return URL(string: encoded)
    }

    /// O host é da rede local? (para a dica de erro de conexão)
    static func isLocalHost(_ rawHost: String?) -> Bool {
        guard let rawHost else { return false }
        let name = rawHost.lowercased()
        if name == "localhost" || name.hasSuffix(".local") { return true }
        if name.contains(":") { return true } // IPv6 literal
        guard isIPv4(name) else { return !name.contains(".") }
        let parts = name.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || parts[0] == 127
            || (parts[0] == 172 && (16...31).contains(parts[1]))
            || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 169 && parts[1] == 254)
            || (parts[0] == 100 && (64...127).contains(parts[1]))
    }

    private static func searchURL(_ text: String) -> URL? {
        let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        return URL(string: "https://www.google.com/search?q=\(query)")
    }

    private struct HostPart {
        var name: String          // sem colchetes, sem porta, sem ponto final
        var hasPort: Bool
        var isIPv6Literal: Bool
    }

    /// Extrai o host de `host[:porta][/caminho]`, `[ipv6][:porta]` etc.
    /// Retorna nil se a porta for inválida (aí vira pesquisa).
    private static func hostPart(of bare: String) -> HostPart? {
        var authority = bare
        if let cut = bare.firstIndex(where: { "/?#".contains($0) }) {
            authority = String(bare[..<cut])
        }
        if let at = authority.lastIndex(of: "@") {
            authority = String(authority[authority.index(after: at)...])
        }
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return nil }
            let inside = String(authority[authority.index(after: authority.startIndex)..<close])
            let rest = String(authority[authority.index(after: close)...])
            if rest.isEmpty {
                return HostPart(name: inside, hasPort: false, isIPv6Literal: true)
            }
            guard rest.hasPrefix(":"), isValidPort(String(rest.dropFirst())) else { return nil }
            return HostPart(name: inside, hasPort: true, isIPv6Literal: true)
        }
        var name = authority
        var hasPort = false
        if let colon = authority.lastIndex(of: ":") {
            let port = String(authority[authority.index(after: colon)...])
            guard isValidPort(port) else { return nil }
            name = String(authority[..<colon])
            hasPort = true
        }
        if name.hasSuffix(".") { name = String(name.dropLast()) }
        guard !name.isEmpty else { return nil }
        return HostPart(name: name, hasPort: hasPort, isIPv6Literal: false)
    }

    private static func isValidPort(_ port: String) -> Bool {
        guard !port.isEmpty, port.allSatisfy({ $0.isNumber }),
              let value = Int(port) else { return false }
        return (1...65535).contains(value)
    }

    private static func isPlausibleHost(_ name: String) -> Bool {
        if name.contains(":") { // IPv6 literal: hex, ':' e '.' (mapeado)
            return name.allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." }
        }
        // IP malformado (ex.: 999.1.1.1) não é endereço: vira pesquisa.
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        if labels.count == 4, labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber } }) {
            return isIPv4(name)
        }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." || $0 == "_" }
            && !name.hasPrefix(".") && !name.hasPrefix("-")
            && !name.contains("..")
    }

    private static func isIPv4(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3
                && part.allSatisfy { $0.isNumber }
                && (Int(part).map { (0...255).contains($0) } ?? false)
        }
    }

    /// IPv4 com zero à esquerda (010.0.0.1) é normalizado para decimal,
    /// para o resolvedor não interpretar como octal.
    private static func normalized(_ bare: String, host: HostPart) -> String {
        guard isIPv4(host.name) else { return bare }
        let clean = host.name.split(separator: ".")
            .map { String(Int($0) ?? 0) }.joined(separator: ".")
        guard clean != host.name, bare.lowercased().hasPrefix(host.name) else { return bare }
        return clean + String(bare.dropFirst(host.name.count))
    }
}

/// WKWebView com área segura inferior própria: o valor vira o
/// `env(safe-area-inset-bottom)` da página, então rodapé FIXO do site
/// (botão/chat grudado embaixo, que o `contentInset` não move) sobe
/// para cima das cápsulas de vidro em vez de ficar escondido atrás.
final class MuseWebView: WKWebView {
    var extraBottomSafeArea: CGFloat = 0 {
        didSet {
            if oldValue != extraBottomSafeArea { setNeedsLayout() }
        }
    }
    override var safeAreaInsets: UIEdgeInsets {
        var insets = super.safeAreaInsets
        insets.bottom = max(insets.bottom, extraBottomSafeArea)
        return insets
    }
}

final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    /// Esquema externo real (tel:, mailto:...) aguardando confirmação do usuário.
    @Published var pendingExternal: URL?
    /// Aviso visível quando site pede câmera/microfone negados no iOS.
    @Published var mediaPermissionMessage: String?
    @Published var tabs: [Tab] = [Tab(url: nil)]
    @Published var active = 0
    @Published var address = ""
    @Published var incognito = false
    @Published var adblock = UserDefaults.standard.object(forKey: "adblock") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(adblock, forKey: "adblock")
            // Aplica/remove as listas em todas as guias, mas recarrega só
            // a guia ativa com página real: recarregar todas desperdiçava
            // rede/memória e tentava recarregar a tela inicial.
            for web in webViews.values { Adblock.setEnabled(adblock, on: web) }
            if let tab = activeTab, tab.url != nil {
                webViews[tab.id]?.reload()
            }
        }
    }
    /// Liquid Glass ligado (padrão) ou fundo sólido. Persistido:
    /// a escolha do menu sobrevive ao fechar e reabrir o app.
    @Published var liquidGlass = UserDefaults.standard.object(
        forKey: "liquidGlass") as? Bool ?? true {
        didSet { UserDefaults.standard.set(liquidGlass, forKey: "liquidGlass") }
    }
    @Published var favorites: [SavedPage] = BrowserModel.load("favorites")
    @Published var history: [SavedPage] = BrowserModel.load("history")
    @Published var downloads: [DownloadRecord] = BrowserModel.load("downloads")
    /// A abertura anterior não chegou a estabilizar (fechou sozinho):
    /// nesta sessão o bloqueador não é aplicado automaticamente, para
    /// quebrar um possível ciclo de crash na compilação das listas.
    /// Ligar/desligar o bloqueador no menu volta a aplicar na hora.
    @Published private(set) var safeMode = false
    // Estado de navegação da guia ativa (KVO no WKWebView), para
    // progresso, parar/recarregar e voltar/avançar desabilitados.
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var currentURLString: String?
    var webViews: [UUID: WKWebView] = [:]
    private var observations: [NSKeyValueObservation] = []
    private var downloadIDs: [ObjectIdentifier: UUID] = [:]
    private var downloadIncognito: [ObjectIdentifier: Bool] = [:]
    private var lastExternalAt = Date.distantPast
    /// Fila serial de gravação: salvar fora da thread principal, sempre
    /// na ordem (uma gravação antiga nunca sobrescreve uma nova, e a
    /// limpeza de dados enfileirada depois vence gravações anteriores).
    private static let saveQueue = DispatchQueue(
        label: "br.com.muse.browser.save", qos: .utility)

    /// Guia ativa com guarda de índice: nenhuma view acessa
    /// `tabs[active]` direto (dessincronização rápida = crash).
    var activeTab: Tab? {
        tabs.indices.contains(active) ? tabs[active] : tabs.first
    }

    override init() {
        super.init()
        let defaults = UserDefaults.standard
        safeMode = defaults.bool(forKey: "muse.launchIncomplete")
        defaults.set(true, forKey: "muse.launchIncomplete")
        // Sobreviveu aos primeiros segundos: abertura considerada boa.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.markLaunchStable()
        }
    }

    /// Abertura estável: chamado após 8 s OU ao ir para segundo plano
    /// normalmente — fechar rápido de propósito não pausa mais o
    /// bloqueador na próxima abertura (falso positivo do modo seguro).
    func markLaunchStable() {
        UserDefaults.standard.set(false, forKey: "muse.launchIncomplete")
    }

    private static func storeURL(_ key: String) -> URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                                 in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("muse-\(key).json")
    }
    private static func load<T: Decodable>(_ key: String) -> [T] {
        if let file = storeURL(key), let data = try? Data(contentsOf: file),
           let value = try? JSONDecoder().decode([T].self, from: data) { return value }
        // Migração: dados antigos no UserDefaults.
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode([T].self, from: data) else { return [] }
        return value
    }
    private func save<T: Encodable>(_ value: [T], _ key: String) {
        // Codificar e gravar fora da thread principal (sem micro-engasgo
        // ao navegar); a fila serial mantém a ordem das gravações.
        Self.saveQueue.async {
            guard let data = try? JSONEncoder().encode(value),
                  let file = Self.storeURL(key) else { return }
            try? data.write(to: file,
                            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
    func clearBrowsingData() {
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        history = []; downloads = []
        pendingExternal = nil
        for index in tabs.indices {
            tabs[index].navigationError = nil
            tabs[index].lastAttempt = nil
        }
        // Remoção na mesma fila serial: gravações anteriores rodam antes
        // e não ressuscitam histórico/downloads depois da limpeza.
        Self.saveQueue.async {
            for key in ["history", "downloads"] {
                if let file = Self.storeURL(key) {
                    try? FileManager.default.removeItem(at: file)
                }
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = documents.appendingPathComponent("Downloads", isDirectory: true)
        if let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in items { try? FileManager.default.removeItem(at: item) }
        }
    }

    func webView(for tab: Tab) -> WKWebView {
        if let existing = webViews[tab.id] { return existing }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if tab.isIncognito { config.websiteDataStore = .nonPersistent() }
        let web = MuseWebView(frame: .zero, configuration: config)
        web.allowsBackForwardNavigationGestures = true
        web.navigationDelegate = self
        web.uiDelegate = self
        if adblock && !safeMode { Adblock.apply(to: web) }
        // Guia sem URL mostra a tela inicial NATIVA (SwiftUI); o WebView
        // fica em branco atrás. Antes carregava HTML com baseURL
        // https://inicio.muse/, que sujava barra e histórico e quebrava
        // o Voltar tentando abrir esse host inexistente na rede.
        if let url = tab.url {
            web.load(URLRequest(url: url))
        }
        webViews[tab.id] = web
        if tab.id == activeTab?.id { bindNavigationState() }
        return web
    }

    /// Observa progresso/voltar/avançar/carregando/URL da guia ativa.
    func bindNavigationState() {
        observations = []
        canGoBack = false; canGoForward = false
        isLoading = false; progress = 0; currentURLString = nil
        guard let tab = activeTab, let web = webViews[tab.id] else { return }
        updateNavigationState(from: web)
        observations = [
            web.observe(\.canGoBack, options: [.new]) { [weak self] web, _ in
                DispatchQueue.main.async { self?.updateNavigationState(from: web) }
            },
            web.observe(\.canGoForward, options: [.new]) { [weak self] web, _ in
                DispatchQueue.main.async { self?.updateNavigationState(from: web) }
            },
            web.observe(\.isLoading, options: [.new]) { [weak self] web, _ in
                DispatchQueue.main.async { self?.updateNavigationState(from: web) }
            },
            web.observe(\.estimatedProgress, options: [.new]) { [weak self] web, _ in
                DispatchQueue.main.async { self?.updateNavigationState(from: web) }
            },
            web.observe(\.url, options: [.new]) { [weak self] web, _ in
                DispatchQueue.main.async { self?.updateNavigationState(from: web) }
            },
        ]
    }

    private func updateNavigationState(from web: WKWebView) {
        // Só a guia ativa manda no estado da barra; guia de fundo, não.
        guard let tab = activeTab, webViews[tab.id] === web else { return }
        canGoBack = web.canGoBack
        canGoForward = web.canGoForward
        isLoading = web.isLoading
        progress = web.estimatedProgress
        if let url = web.url, url.scheme == "http" || url.scheme == "https",
           url.host != "inicio.muse" {
            currentURLString = url.absoluteString
        }
    }

    func navigate(_ input: String) {
        guard let url = AddressBar.resolve(input), tabs.indices.contains(active) else { return }
        tabs[active].navigationError = nil
        tabs[active].lastAttempt = url
        tabs[active].url = url
        // Mostra na barra o endereço de verdade que está sendo aberto
        // (ex.: 10.0.0.1 vira http://10.0.0.1), não o texto cru.
        address = url.absoluteString
        webView(for: tabs[active]).load(URLRequest(url: url))
        bindNavigationState()
    }

    func retryLastAttempt() {
        guard tabs.indices.contains(active),
              let url = tabs[active].lastAttempt else { return }
        tabs[active].navigationError = nil
        webView(for: tabs[active]).load(URLRequest(url: url))
    }

    func dismissNavigationError() {
        guard tabs.indices.contains(active) else { return }
        tabs[active].navigationError = nil
    }

    func newTab(url: URL? = nil) {
        tabs.append(Tab(url: url, isIncognito: incognito))
        active = tabs.count - 1
        address = url?.absoluteString ?? ""
        bindNavigationState()
    }

    /// Troca de guia sempre por aqui: barra mostra o endereço da guia
    /// nova e o erro (por guia) acompanha a guia certa.
    func selectTab(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        active = index
        address = tabs[index].url?.absoluteString ?? ""
        bindNavigationState()
    }

    func closeTab() { closeTab(at: active) }

    func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        let wasActive = index == active
        webViews[tabs[index].id] = nil
        tabs.remove(at: index)
        if tabs.isEmpty { tabs = [Tab(url: nil, isIncognito: incognito)] }
        if index < active { active -= 1 }
        active = min(active, tabs.count - 1)
        if wasActive {
            // Não herdar URL/erro da guia fechada sobre a seguinte.
            address = tabs[active].url?.absoluteString ?? ""
        }
        bindNavigationState()
    }

    func addFavorite() {
        guard let tab = activeTab, let url = tab.url else { return }
        let page = SavedPage(title: tab.title, url: url.absoluteString)
        if !favorites.contains(where: { $0.url == page.url }) {
            favorites.append(page)
            save(favorites, "favorites")
        }
    }

    func deleteFavorite(id: UUID) {
        favorites.removeAll { $0.id == id }
        save(favorites, "favorites")
    }

    func deleteHistory(id: UUID) {
        history.removeAll { $0.id == id }
        save(history, "history")
    }

    func downloadFileURL(_ record: DownloadRecord) -> URL? {
        guard record.done, !record.failed else { return nil }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let file = documents.appendingPathComponent("Downloads", isDirectory: true)
            .appendingPathComponent(Self.safeFilename(record.name))
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func deleteDownload(id: UUID) {
        if let record = downloads.first(where: { $0.id == id }),
           let file = downloadFileURL(record) {
            try? FileManager.default.removeItem(at: file)
        }
        downloads.removeAll { $0.id == id }
        save(downloads, "downloads")
    }

    // MARK: WKNavigationDelegate
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        let index = tabs.firstIndex(where: { webViews[$0.id] === webView })
        // Defesa: host da antiga tela inicial em HTML nunca entra na
        // barra, na guia nem no histórico.
        if url.host == "inicio.muse" { return }
        if url.scheme != "http" && url.scheme != "https" {
            // Nunca manter URL https anterior sobre data:/about:/blob: (spoofing).
            if let index {
                tabs[index].url = nil
                if index == active { address = url.scheme == "about" ? "about:blank" : "" }
            }
            return
        }
        if let index {
            tabs[index].url = url
            tabs[index].title = webView.title ?? url.host ?? "Página"
            tabs[index].navigationError = nil
            if index == active {
                address = url.absoluteString
            }
        }
        if let index, !tabs[index].isIncognito {
            history.removeAll { $0.url == url.absoluteString }
            history.insert(SavedPage(title: webView.title ?? url.absoluteString,
                                     url: url.absoluteString), at: 0)
            history = Array(history.prefix(200))
            save(history, "history")
        }
    }

    // Falha de navegação vira aviso visível com o motivo — nunca mais
    // ficar na tela inicial em silêncio achando que não aconteceu nada.
    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        handleFailure(webView, error)
    }

    func webView(_ webView: WKWebView,
                 didFail navigation: WKNavigation!,
                 withError error: Error) {
        handleFailure(webView, error)
    }

    private func handleFailure(_ webView: WKWebView, _ error: Error) {
        let nsError = error as NSError
        // Cancelado (troca de página/download) e "frame load interrupted"
        // (download ou política nossa) não são erro para o usuário.
        if nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        // Erro fica guardado NA guia que falhou: guia de fundo não
        // interrompe a tela, e ao trocar para ela o aviso dela aparece.
        guard let index = tabs.firstIndex(where: { webViews[$0.id] === webView })
        else { return }
        let failedURL = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            ?? tabs[index].lastAttempt
        let host = failedURL?.host ?? "o endereço"
        let reason: String
        switch nsError.code {
        case NSURLErrorTimedOut:
            reason = "\(host) demorou demais para responder."
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            reason = "Não encontrei \(host). Confira se o endereço está certo."
        case NSURLErrorCannotConnectToHost:
            reason = "\(host) recusou a conexão ou não respondeu."
        case NSURLErrorNetworkConnectionLost:
            reason = "A conexão caiu no meio do caminho."
        case NSURLErrorNotConnectedToInternet:
            reason = "Sem internet no momento."
        case NSURLErrorAppTransportSecurityRequiresSecureConnection:
            reason = "\(host) só aceita HTTP, e o iOS bloqueou a conexão sem criptografia fora da rede local."
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid, NSURLErrorClientCertificateRejected,
             NSURLErrorClientCertificateRequired:
            reason = "O certificado de segurança de \(host) não foi aceito (comum em roteador com HTTPS próprio)."
        default:
            reason = "Não foi possível abrir \(host): \(error.localizedDescription)"
        }
        var message = reason
        if AddressBar.isLocalHost(failedURL?.host) {
            message += " Confira se o iPhone está no mesmo Wi-Fi do aparelho e se a permissão de Rede Local está ligada em Ajustes → Muse Browser."
        }
        tabs[index].navigationError = message
        if let failedURL {
            tabs[index].lastAttempt = failedURL
            if index == active { address = failedURL.absoluteString }
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url,
              let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow)
            return
        }
        if scheme == "http" || scheme == "https" {
            let method = navigationAction.request.httpMethod?.uppercased() ?? "GET"
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
            } else if (method == "GET" || method == "HEAD")
                        && (navigationAction.targetFrame?.isMainFrame ?? true)
                        && (navigationAction.navigationType == .linkActivated
                            || navigationAction.targetFrame == nil) {
                // Toque em link http/https: cancelar e carregar
                // programaticamente na MESMA guia. Um toque direto
                // deixaria o iOS tratar como universal link e abrir o
                // app externo (Google, YouTube, Instagram...); o load
                // programático não dispara universal link e fica no
                // navegador. Só GET/HEAD: POST (login, checkout,
                // formulário) segue normal, sem perder o corpo.
                decisionHandler(.cancel)
                webView.load(navigationAction.request)
            } else {
                decisionHandler(.allow)
            }
            return
        }
        if ["tel", "mailto", "sms", "facetime", "facetime-audio"].contains(scheme) {
            // Esquema externo real: só sai do navegador com confirmação.
            decisionHandler(.cancel)
            if pendingExternal == nil,
               Date().timeIntervalSince(lastExternalAt) > 2 {
                lastExternalAt = Date()
                pendingExternal = url
            }
            return
        }
        if ["about", "data", "blob"].contains(scheme) {
            // data:text/html no quadro principal facilita spoofing: bloqueia.
            let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            if scheme == "data" && mainFrame {
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
            return
        }
        // Qualquer outro esquema (apps de terceiros etc.) não abre sozinho.
        decisionHandler(.cancel)
    }

    // window.open / target="_blank": carrega na mesma guia, nunca fora.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            webView.load(navigationAction.request)
        }
        return nil
    }

    // Câmera/microfone pedidos por um site (ex.: microfone da pesquisa
    // do Google): permissão EXPLÍCITA. Antes era só `.prompt`, que
    // delegava ao sistema e o pedido morria em silêncio — o botão de
    // microfone não fazia nada. Agora: confere a permissão do app no
    // iOS (descrições de uso no Info.plist; sem elas o iOS derruba o
    // app), pede ao sistema se ainda não foi perguntado e concede ou
    // nega ao WebKit com a resposta real. Negado antes no iOS = aviso
    // visível dizendo onde reativar, nunca silêncio.
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // Captura só em contexto seguro (HTTPS ou aparelho local).
        let host = origin.host.lowercased()
        guard origin.protocol == "https" || host == "localhost"
                || AddressBar.isLocalHost(host) else {
            decisionHandler(.deny)
            return
        }
        var needed: [AVMediaType] = []
        if type == .microphone || type == .cameraAndMicrophone {
            needed.append(.audio)
        }
        if type == .camera || type == .cameraAndMicrophone {
            needed.append(.video)
        }
        requestCaptureAccess(needed) { granted in
            DispatchQueue.main.async {
                if granted {
                    if needed.contains(.audio) { Self.activateAudioSession() }
                    decisionHandler(.grant)
                } else {
                    self.mediaPermissionMessage =
                        "O site pediu \(type == .camera ? "a câmera" : "o microfone"), "
                        + "mas o acesso está negado para o Muse Browser. "
                        + "Reative em Ajustes → Muse Browser → "
                        + "\(type == .camera ? "Câmera" : "Microfone") e toque de novo."
                    decisionHandler(.deny)
                }
            }
        }
    }

    /// Pede cada permissão ainda não decidida, uma por vez; já negada
    /// ou restrita nem pergunta (o iOS não mostra o pedido de novo).
    private func requestCaptureAccess(_ types: [AVMediaType],
                                      completion: @escaping (Bool) -> Void) {
        guard let first = types.first else { completion(true); return }
        let rest = Array(types.dropFirst())
        switch AVCaptureDevice.authorizationStatus(for: first) {
        case .authorized:
            requestCaptureAccess(rest, completion: completion)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: first) { granted in
                if granted {
                    self.requestCaptureAccess(rest, completion: completion)
                } else {
                    completion(false)
                }
            }
        default:
            completion(false)
        }
    }

    /// Sessão de áudio pronta para gravar sem tirar o som do
    /// alto-falante (microfone de site em modo só-reprodução capta
    /// silêncio em alguns aparelhos).
    private static func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default,
                                 options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction,
                 didBecome download: WKDownload) { start(download, from: webView) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse,
                 didBecome download: WKDownload) { start(download, from: webView) }

    private func start(_ download: WKDownload, from webView: WKWebView) {
        download.delegate = self
        let tabIncognito = tabs.first(where: { webViews[$0.id] === webView })?.isIncognito ?? false
        downloadIncognito[ObjectIdentifier(download)] = tabIncognito
        let record = DownloadRecord(
            name: download.originalRequest?.url?.lastPathComponent ?? "download",
            url: tabIncognito ? "" : (download.originalRequest?.url?.absoluteString ?? ""))
        downloadIDs[ObjectIdentifier(download)] = record.id
        if !tabIncognito {
            downloads.insert(record, at: 0)
            save(downloads, "downloads")
        }
    }

    // MARK: WKDownloadDelegate
    func download(_ download: WKDownload,
                  decideDestinationUsing response: URLResponse,
                  suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = documents.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var dest = dir.appendingPathComponent(Self.safeFilename(suggestedFilename))
        var n = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            let ext = dest.pathExtension
            let base = dest.deletingPathExtension().lastPathComponent
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            n += 1
        }
        if downloadIncognito[ObjectIdentifier(download)] != true,
           let id = downloadIDs[ObjectIdentifier(download)],
           let index = downloads.firstIndex(where: { $0.id == id }) {
            downloads[index].name = dest.lastPathComponent
            save(downloads, "downloads")
        }
        // Confirma destino dentro de Downloads (path traversal).
        let base = dir.standardizedFileURL.path + "/"
        if !dest.standardizedFileURL.path.hasPrefix(base) {
            dest = dir.appendingPathComponent("download")
        }
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) { finish(download, failed: false) }
    func download(_ download: WKDownload, didFailWithError error: Error,
                  resumeData: Data?) { finish(download, failed: true) }

    static func safeFilename(_ raw: String) -> String {
        var name = URL(fileURLWithPath: raw).lastPathComponent
        name = name.replacingOccurrences(of: "\\", with: "_")
        let bidi: Set<UnicodeScalar> = ["\u{202A}","\u{202B}","\u{202C}","\u{202D}","\u{202E}",
                                        "\u{2066}","\u{2067}","\u{2068}","\u{2069}"]
        name = String(name.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F && !bidi.contains($0) })
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if name.isEmpty || name == ".." { return "download" }
        if name.count > 180 { name = String(name.prefix(180)) }
        return name
    }

    private func finish(_ download: WKDownload, failed: Bool) {
        let wasIncognito = downloadIncognito.removeValue(forKey: ObjectIdentifier(download)) == true
        guard !wasIncognito,
              let id = downloadIDs.removeValue(forKey: ObjectIdentifier(download)),
              let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        downloads[index].done = !failed
        downloads[index].failed = failed
        save(downloads, "downloads")
    }
}

enum Adblock {
    // Listas divididas: cada uma abaixo do limite de regras do WebKit.
    private static let files = ["adblock-hosts-1", "adblock-hosts-2",
                                "adblock-hosts-3", "adblock-hosts-4",
                                "adblock-hosts-5", "adblock-hosts-6",
                                "adblock-paths", "adblock-cosmetic"]
    /// Versão das regras no identificador do cache do WebKit. SUBIR este
    /// texto sempre que os JSONs das listas mudarem, senão o WebKit
    /// continua usando o cache antigo. Na 1.20.14 as listas são as
    /// mesmas da 1.20.9–1.20.13, então o valor fica igual de propósito
    /// (sem recompilar ~41 MB na primeira abertura da atualização).
    private static let rulesVersion = "1.20.9"
    private static var compiled: [WKContentRuleList] = []
    private static var compiling = false
    private static var loadedAll = false
    private static var nextIndex = 0
    /// Desligar durante a compilação não pode ser desfeito quando a
    /// compilação termina: toda etapa confere esta flag na thread
    /// principal antes de anexar qualquer lista.
    private static var enabled = true
    private static var waiting: [WeakWebView] = []
    private static let applied = NSMapTable<WKWebView, NSNumber>.weakToStrongObjects()

    private final class WeakWebView {
        weak var web: WKWebView?
        init(_ web: WKWebView) { self.web = web }
    }

    static func apply(to web: WKWebView) {
        guard enabled else { return }
        // Nada pesado na abertura: se as listas já estão compiladas nesta
        // sessão, só anexa. A primeira compilação é assíncrona (abaixo),
        // nunca bloqueia a primeira tela.
        if loadedAll {
            attach(compiled, to: web)
            return
        }
        waiting.append(WeakWebView(web))
        guard !compiling else { return }
        compiling = true
        loadNext(nextIndex)
    }

    /// Liga/desliga as listas nesta guia. Quem recarrega é o modelo, e
    /// só a guia ativa com página real (não todas as guias de uma vez).
    static func setEnabled(_ newEnabled: Bool, on web: WKWebView) {
        enabled = newEnabled
        if newEnabled {
            apply(to: web)
        } else {
            waiting = []
            applied.removeObject(forKey: web)
            web.configuration.userContentController.removeAllContentRuleLists()
        }
    }

    private static func attach(_ lists: [WKContentRuleList], to web: WKWebView) {
        guard enabled else { return }
        // Anexar a mesma lista duas vezes é desnecessário; controla por guia.
        guard applied.object(forKey: web) == nil else { return }
        applied.setObject(NSNumber(value: true), forKey: web)
        for list in lists { web.configuration.userContentController.add(list) }
    }

    private static func stopIfDisabled() -> Bool {
        guard !enabled else { return false }
        compiling = false
        waiting = []
        return true
    }

    private static func loadNext(_ index: Int) {
        if stopIfDisabled() { return }
        nextIndex = index
        guard index < files.count else {
            loadedAll = true
            compiling = false
            let webs = waiting.compactMap(\.web); waiting = []
            for web in webs { attach(compiled, to: web) }
            return
        }
        let name = files[index]
        let identifier = "muse-\(name)-\(rulesVersion)"
        // 1) Cache do WebKit: listas compiladas em aberturas anteriores
        //    voltam sem reler os ~41 MB de JSON nem recompilar nada.
        WKContentRuleListStore.default().lookUpContentRuleList(
            forIdentifier: identifier
        ) { list, _ in
            // Callback sempre na thread principal: compiled/compiling/
            // waiting só são mexidos aqui.
            DispatchQueue.main.async {
                if stopIfDisabled() { return }
                if let list {
                    compiled.append(list)
                    loadNext(index + 1)
                    return
                }
                compile(name: name, identifier: identifier, index: index)
            }
        }
    }

    private static func compile(name: String, identifier: String, index: Int) {
        // 2) Sem cache (primeira instalação): ler o JSON fora da thread
        //    principal e compilar de forma assíncrona, uma lista por vez.
        DispatchQueue.global(qos: .utility).async {
            let json = Bundle.main.path(forResource: name, ofType: "json")
                .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            DispatchQueue.main.async {
                if stopIfDisabled() { return }
                guard let json else { loadNext(index + 1); return }
                WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: identifier, encodedContentRuleList: json
                ) { list, _ in
                    DispatchQueue.main.async {
                        if stopIfDisabled() { return }
                        if let list { compiled.append(list) }
                        loadNext(index + 1)
                    }
                }
            }
        }
    }
}

/// Tela inicial nativa em SwiftUI (antes era HTML num WKWebView com
/// baseURL https://inicio.muse/, que sujava barra/histórico). Vidro
/// translúcido real, abertura instantânea, sem flash do WebKit.
struct HomeView: View {
    let incognito: Bool
    let liquidGlass: Bool
    let open: (String) -> Void

    private let shortcuts: [(label: String, mark: String, url: String)] = [
        ("Google", "G", "https://www.google.com"),
        ("YouTube", "▶", "https://www.youtube.com"),
        ("Varejo Fácil", "V", "https://tudodbom.varejofacil.com"),
        ("WhatsApp", "W", "https://web.whatsapp.com"),
        ("Instagram", "I", "https://www.instagram.com"),
        ("GitHub", "GH", "https://github.com"),
        ("Amazon", "a", "https://www.amazon.com.br"),
        ("Shopee", "S", "https://shopee.com.br"),
    ]

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.11, green: 0.06, blue: 0.21),
                                    Color(red: 0.05, green: 0.17, blue: 0.23)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            ScrollView {
                VStack(spacing: 8) {
                    Text("Muse Browser")
                        .font(.largeTitle).bold()
                    Text("1.20.17 · rápido e sem anúncios")
                        .font(.subheadline).opacity(0.75)
                    if incognito {
                        Label("Guia anônima", systemImage: "eye.slash.fill")
                            .font(.caption).bold()
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Color.purple.opacity(0.45), in: Capsule())
                            .padding(.top, 4)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                        GridItem(.flexible()), GridItem(.flexible())],
                              spacing: 14) {
                        ForEach(shortcuts, id: \.label) { shortcut in
                            Button { open(shortcut.url) } label: {
                                VStack(spacing: 6) {
                                    Text(shortcut.mark)
                                        .font(.title2).bold()
                                    Text(shortcut.label)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16).padding(.horizontal, 4)
                                .glassOrSolid(enabled: liquidGlass,
                                              solid: Color(red: 0.16, green: 0.18, blue: 0.28),
                                              in: RoundedRectangle(cornerRadius: 20))
                                .overlay(RoundedRectangle(cornerRadius: 20)
                                    .stroke(Color.white.opacity(0.35), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: 560)
                    .padding(.top, 20)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .padding(.top, 48)
                // Espaço para a barra flutuante não cobrir os atalhos.
                .padding(.bottom, 172)
            }
        }
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView
    /// Altura da barra flutuante: o rodapé do site (botões fixos, chat)
    /// rola para cima dela em vez de ficar escondido atrás do vidro.
    let bottomInset: CGFloat
    func makeUIView(context: Context) -> WKWebView {
        applyInset(webView)
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {
        applyInset(uiView)
    }
    private func applyInset(_ web: WKWebView) {
        // Inset nosso, sem o sistema somar a área segura por cima
        // (dobraria o espaço) nem o WebKit zerar o valor.
        web.scrollView.contentInsetAdjustmentBehavior = .never
        // Rodapé fixo do site sobe via env(safe-area-inset-bottom).
        (web as? MuseWebView)?.extraBottomSafeArea = bottomInset
        if web.scrollView.contentInset.bottom != bottomInset {
            web.scrollView.contentInset.bottom = bottomInset
        }
        if web.scrollView.verticalScrollIndicatorInsets.bottom != bottomInset {
            web.scrollView.verticalScrollIndicatorInsets.bottom = bottomInset
        }
    }
}

struct BrowserView: View {
    @StateObject private var model = BrowserModel()
    @State private var sheet: SheetKind?
    @FocusState private var addressFocused: Bool
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    enum SheetKind: String, Identifiable {
        case tabs, favorites, history, downloads
        var id: String { rawValue }
    }

    /// iPhone deitado: barra em uma linha só, sem comer a tela.
    private var compact: Bool { verticalSizeClass == .compact }
    // Altura real das cápsulas + respiro: retrato = endereço (~44) +
    // espaçamento (6) + ícones (~40) + margem (8) + área segura do
    // aparelho (~34 no XR) + folga; paisagem = uma linha (~44) +
    // margem + área segura menor. Os 124/64 antigos ficavam curtos e
    // a barra cobria o rodapé da página (vídeo no XR).
    private var bottomInset: CGFloat { compact ? 88 : 160 }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let tab = model.activeTab {
                if tab.url == nil {
                    HomeView(incognito: tab.isIncognito, liquidGlass: model.liquidGlass) { model.navigate($0) }
                        .id(tab.id)
                } else {
                    WebViewRepresentable(webView: model.webView(for: tab),
                                         bottomInset: bottomInset)
                        .id(tab.id)
                        .ignoresSafeArea(edges: .bottom)
                }
            }

            // Aviso de erro de navegação da guia ativa (topo), com
            // tentar de novo. Erro é por guia: não vaza para outra.
            if let message = model.activeTab?.navigationError {
                VStack {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.yellow)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Não foi possível abrir").bold()
                            Text(message).font(.subheadline)
                            Button("Tentar de novo") { model.retryLastAttempt() }
                                .font(.subheadline).bold()
                        }
                        Spacer()
                        Button { model.dismissNavigationError() } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                    }
                    .padding(14)
                    .glassOrSolid(enabled: model.liquidGlass,
                                  solid: Color(uiColor: .secondarySystemBackground),
                                  in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18)
                        .stroke(Color.white.opacity(0.35), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }

            // Barra inferior flutuante de vidro (layout original inspirado
            // no padrão de navegadores móveis; sem marca/código de terceiros).
            Group {
                if compact {
                    // Paisagem: uma linha só — voltar/avançar, endereço,
                    // nova guia, guias e menu.
                    HStack(spacing: 14) {
                        backButton
                        forwardButton
                        addressCapsule
                        newTabButton
                        tabsButton
                        menuButton
                    }
                    .font(.title3)
                } else {
                    VStack(spacing: 6) {
                        addressCapsule
                        // Com o teclado aberto a linha de ícones some:
                        // espaço acima do teclado é para digitar.
                        if !addressFocused {
                            iconRow
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .foregroundColor(.primary)
            .animation(.easeInOut(duration: 0.2), value: addressFocused)
        }
        .onAppear { model.bindNavigationState() }
        .onChange(of: model.active) { _ in model.bindNavigationState() }
        .onChange(of: scenePhase) { phase in
            // Foi para segundo plano normalmente: abertura estável,
            // sem falso positivo do modo seguro na próxima abertura.
            if phase == .background { model.markLaunchStable() }
        }
        .onChange(of: model.currentURLString) { newValue in
            // URL real da página (inclusive navegação interna do site)
            // acompanha na barra — sem brigar com quem está digitando.
            if !addressFocused, let newValue, model.activeTab?.url != nil {
                model.address = newValue
            }
        }
        // Um alerta só para os dois casos (link externo e
        // câmera/microfone negados): dois `.alert` na mesma view
        // brigam no SwiftUI e um deles para de aparecer.
        .alert(model.mediaPermissionMessage != nil ? "Câmera/microfone"
               : model.pendingExternal?.scheme == "tel" ? "Ligar para este número?"
               : model.pendingExternal?.scheme == "mailto" ? "Enviar e-mail?"
               : "Abrir fora do Muse Browser?",
               isPresented: Binding(
                   get: { model.pendingExternal != nil
                       || model.mediaPermissionMessage != nil },
                   set: { if !$0 {
                       model.pendingExternal = nil
                       model.mediaPermissionMessage = nil
                   } })) {
            if model.mediaPermissionMessage != nil {
                Button("Entendi", role: .cancel) {
                    model.mediaPermissionMessage = nil
                }
            } else {
                Button("Cancelar", role: .cancel) { model.pendingExternal = nil }
                Button("Abrir") {
                    if let url = model.pendingExternal {
                        UIApplication.shared.open(url)
                    }
                    model.pendingExternal = nil
                }
            }
        } message: {
            Text(model.mediaPermissionMessage
                 ?? model.pendingExternal?.absoluteString ?? "")
        }
        .sheet(item: $sheet) { kind in
            NavigationView {
                Group {
                    switch kind {
                    case .tabs:
                        tabsSheet
                    case .favorites:
                        PageListView(pages: model.favorites,
                                     emptyTitle: "Nenhum favorito ainda",
                                     emptyIcon: "star",
                                     onOpen: { page in
                                         if let url = URL(string: page.url) {
                                             model.newTab(url: url)
                                         }
                                         sheet = nil
                                     },
                                     onDelete: { model.deleteFavorite(id: $0) })
                    case .history:
                        PageListView(pages: model.history,
                                     emptyTitle: "Histórico vazio",
                                     emptyIcon: "clock",
                                     onOpen: { page in
                                         if let url = URL(string: page.url) {
                                             model.newTab(url: url)
                                         }
                                         sheet = nil
                                     },
                                     onDelete: { model.deleteHistory(id: $0) })
                    case .downloads:
                        downloadsSheet
                    }
                }
                .navigationTitle(title(for: kind))
                .toolbar {
                    if kind == .tabs {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                model.newTab()
                                sheet = nil
                            } label: {
                                Label("Nova guia", systemImage: "plus")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Peças da barra

    private var addressCapsule: some View {
        HStack(spacing: 8) {
            // Escudo: bloqueador ligado, desligado ou pausado no modo seguro.
            Image(systemName: model.adblock && !model.safeMode
                  ? "shield.fill" : "shield.slash")
                .font(.caption2)
                .foregroundColor(model.adblock && !model.safeMode ? .green : .secondary)
            if model.activeTab?.isIncognito == true {
                Image(systemName: "eye.slash.fill")
                    .font(.caption2).foregroundColor(.purple)
            }
            if model.address.hasPrefix("https://") {
                Image(systemName: "lock.fill").font(.caption2)
            } else if model.address.hasPrefix("http://") {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2).foregroundColor(.yellow)
            }
            TextField("Pesquisar ou digitar endereço", text: $model.address)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .keyboardType(.webSearch)
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit {
                    addressFocused = false
                    model.navigate(model.address)
                }
            if addressFocused {
                if !model.address.isEmpty {
                    Button { model.address = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline).foregroundColor(.secondary)
                    }
                }
                Button("Cancelar") {
                    model.address = model.activeTab?.url?.absoluteString ?? ""
                    addressFocused = false
                }
                .font(.subheadline)
            } else if model.isLoading {
                Button {
                    if let tab = model.activeTab {
                        model.webViews[tab.id]?.stopLoading()
                    }
                } label: {
                    Image(systemName: "xmark").font(.subheadline)
                }
            } else {
                Button {
                    if let tab = model.activeTab {
                        model.webView(for: tab).reload()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.subheadline)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glassOrSolid(enabled: model.liquidGlass,
                      solid: Color(uiColor: .secondarySystemBackground),
                      in: Capsule())
        .overlay(Capsule().stroke(
            model.activeTab?.isIncognito == true
                ? Color.purple.opacity(0.7) : Color.white.opacity(0.35),
            lineWidth: model.activeTab?.isIncognito == true ? 1.5 : 0.5))
        // Linha fina de progresso na base da cápsula.
        .overlay(alignment: .bottomLeading) {
            if model.isLoading, model.progress > 0, model.progress < 1 {
                GeometryReader { geo in
                    Capsule().fill(Color.accentColor)
                        .frame(width: geo.size.width * CGFloat(model.progress),
                               height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 16)
                .padding(.bottom, 2)
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        // Deslizar na barra troca de guia.
        .gesture(DragGesture(minimumDistance: 40).onEnded { value in
            if value.translation.width < -40, model.active + 1 < model.tabs.count {
                model.selectTab(model.active + 1)
            } else if value.translation.width > 40, model.active > 0 {
                model.selectTab(model.active - 1)
            }
        })
    }

    private var backButton: some View {
        Button {
            if let tab = model.activeTab { model.webViews[tab.id]?.goBack() }
        } label: {
            Image(systemName: "chevron.left")
        }
        .disabled(!model.canGoBack)
        .opacity(model.canGoBack ? 1 : 0.35)
    }

    private var forwardButton: some View {
        Button {
            if let tab = model.activeTab { model.webViews[tab.id]?.goForward() }
        } label: {
            Image(systemName: "chevron.right")
        }
        .disabled(!model.canGoForward)
        .opacity(model.canGoForward ? 1 : 0.35)
    }

    private var newTabButton: some View {
        Button { model.newTab() } label: { Image(systemName: "plus") }
    }

    private var tabsButton: some View {
        Button { sheet = .tabs } label: {
            ZStack {
                Image(systemName: "square.on.square")
                Text("\(model.tabs.count)").font(.caption2).offset(y: 1)
            }
        }
    }

    private var menuButton: some View {
        Menu {
            Button("Nova guia") { model.newTab() }
            Button("Adicionar aos favoritos") { model.addFavorite() }
            Button("Favoritos") { sheet = .favorites }
            Button("Histórico") { sheet = .history }
            Button("Downloads") { sheet = .downloads }
            Button(model.incognito ? "Sair do modo anônimo" : "Modo anônimo") {
                model.incognito.toggle()
                model.newTab()
            }
            Button(model.adblock ? "Bloqueador: ligado" : "Bloqueador: desligado") {
                model.adblock.toggle()
            }
            Button(model.liquidGlass ? "Liquid Glass: ligado" : "Liquid Glass: desligado") {
                model.liquidGlass.toggle()
            }
            Button("Limpar dados de navegação", role: .destructive) {
                model.clearBrowsingData()
            }
            if let url = model.activeTab?.url {
                ShareLink("Compartilhar página", item: url)
            }
            if model.safeMode {
                Text("Modo seguro: bloqueador pausado nesta abertura")
            }
            Text("Muse Browser 1.20.17")
        } label: {
            Image(systemName: "ellipsis")
        }
    }

    private var iconRow: some View {
        HStack {
            backButton
            Spacer()
            forwardButton
            Spacer()
            newTabButton
            Spacer()
            tabsButton
            Spacer()
            menuButton
        }
        .font(.title3)
        .padding(.horizontal, 22).padding(.vertical, 8)
        .glassOrSolid(enabled: model.liquidGlass,
                      solid: Color(uiColor: .secondarySystemBackground),
                      in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
    }

    // MARK: Folhas

    private var tabsSheet: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                      spacing: 14) {
                ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: tab.isIncognito ? "eye.slash" : "globe")
                            Spacer()
                            if index == model.active {
                                Image(systemName: "checkmark.circle.fill")
                            }
                            // Fechar ESTA guia, sem sair da grade.
                            Button {
                                model.closeTab(at: index)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        Text(tab.title).lineLimit(2)
                            .font(.subheadline).bold()
                        Text(tab.url?.host ?? "Página inicial")
                            .font(.caption).foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                    .padding(12)
                    .glassOrSolid(enabled: model.liquidGlass,
                                  solid: Color(uiColor: .secondarySystemBackground),
                                  in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18)
                        .stroke(index == model.active ? Color.accentColor
                                : Color.white.opacity(0.25), lineWidth: 1.5))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.selectTab(index)
                        sheet = nil
                    }
                }
            }
            .padding()
        }
    }

    private var downloadsSheet: some View {
        Group {
            if model.downloads.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle")
                        .font(.largeTitle).foregroundColor(.secondary)
                    Text("Nenhum download ainda").foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(model.downloads) { item in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.name)
                                Text(item.failed ? "Falhou"
                                     : item.done ? "Concluído" : "Baixando…")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            // Abrir/compartilhar o arquivo concluído.
                            if let file = model.downloadFileURL(item) {
                                ShareLink(item: file) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                model.deleteDownload(id: item.id)
                            } label: {
                                Label("Excluir", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private func title(for kind: SheetKind) -> String {
        switch kind {
        case .tabs: return "Guias"
        case .favorites: return "Favoritos"
        case .history: return "Histórico"
        case .downloads: return "Downloads"
        }
    }
}

/// Favoritos/Histórico: domínio como subtítulo, busca, estado vazio e
/// deslizar para excluir.
struct PageListView: View {
    let pages: [SavedPage]
    let emptyTitle: String
    let emptyIcon: String
    let onOpen: (SavedPage) -> Void
    let onDelete: (UUID) -> Void
    @State private var search = ""

    private var filtered: [SavedPage] {
        guard !search.isEmpty else { return pages }
        return pages.filter {
            $0.title.localizedCaseInsensitiveContains(search)
                || $0.url.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        Group {
            if pages.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: emptyIcon)
                        .font(.largeTitle).foregroundColor(.secondary)
                    Text(emptyTitle).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(filtered) { page in
                        Button {
                            onOpen(page)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(page.title).lineLimit(1)
                                Text(URL(string: page.url)?.host ?? page.url)
                                    .font(.caption).foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        offsets.map { filtered[$0].id }.forEach(onDelete)
                    }
                }
                .searchable(text: $search, prompt: "Buscar")
            }
        }
    }
}
