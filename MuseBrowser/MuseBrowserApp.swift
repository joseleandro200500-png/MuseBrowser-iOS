import SwiftUI
import UIKit
import WebKit

// Muse Browser iOS 1.20.13 — SwiftUI + WKWebView (WebKit, regra da Apple:
// nenhum outro motor é permitido no iPhone; sem extensões do Chrome).

@main
struct MuseBrowserApp: App {
    var body: some Scene {
        WindowGroup { BrowserView() }
    }
}

struct Tab: Identifiable {
    let id = UUID()
    var url: URL?
    var title: String = "Nova guia"
    var isIncognito: Bool = false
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
            if let url = URL(string: text), url.host != nil { return url }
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
            return URL(string: "http://" + normalized(bare, host: host))
        }
        if name.contains(".") {
            return URL(string: "https://" + bare)
        }
        // Palavra única sem ponto/porta/caminho: pesquisa.
        return searchURL(text)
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

final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    /// Esquema externo real (tel:, mailto:...) aguardando confirmação do usuário.
    @Published var pendingExternal: URL?
    @Published var tabs: [Tab] = [Tab(url: nil)]
    @Published var active = 0
    @Published var address = ""
    /// Erro da última navegação da guia ativa, em português claro.
    /// Sem isto a falha era silenciosa: a tela inicial continuava
    /// aberta e parecia que digitar o endereço não fazia nada.
    @Published var navigationError: String?
    private var lastAttempt: URL?
    @Published var incognito = false
    @Published var adblock = UserDefaults.standard.object(forKey: "adblock") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(adblock, forKey: "adblock")
            for web in webViews.values { Adblock.setEnabled(adblock, on: web) }
        }
    }
    @Published var favorites: [SavedPage] = BrowserModel.load("favorites")
    @Published var history: [SavedPage] = BrowserModel.load("history")
    @Published var downloads: [DownloadRecord] = BrowserModel.load("downloads")
    /// A abertura anterior não chegou a estabilizar (fechou sozinho):
    /// nesta sessão o bloqueador não é aplicado automaticamente, para
    /// quebrar um possível ciclo de crash na compilação das listas.
    /// Ligar/desligar o bloqueador no menu volta a aplicar na hora.
    @Published private(set) var safeMode = false
    var webViews: [UUID: WKWebView] = [:]
    private var downloadIDs: [ObjectIdentifier: UUID] = [:]
    private var downloadIncognito: [ObjectIdentifier: Bool] = [:]
    private var lastExternalAt = Date.distantPast

    override init() {
        super.init()
        let defaults = UserDefaults.standard
        safeMode = defaults.bool(forKey: "muse.launchIncomplete")
        defaults.set(true, forKey: "muse.launchIncomplete")
        // Sobreviveu aos primeiros segundos: abertura considerada boa.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            defaults.set(false, forKey: "muse.launchIncomplete")
        }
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
        guard let data = try? JSONEncoder().encode(value), let file = Self.storeURL(key) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        UserDefaults.standard.removeObject(forKey: key)
    }
    func clearBrowsingData() {
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        history = []; downloads = []
        save(history, "history"); save(downloads, "downloads")
        for key in ["history", "downloads"] {
            if let file = Self.storeURL(key) { try? FileManager.default.removeItem(at: file) }
            UserDefaults.standard.removeObject(forKey: key)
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
        let web = WKWebView(frame: .zero, configuration: config)
        web.allowsBackForwardNavigationGestures = true
        web.navigationDelegate = self
        web.uiDelegate = self
        if adblock && !safeMode { Adblock.apply(to: web) }
        if let url = tab.url {
            web.load(URLRequest(url: url))
        } else {
            web.loadHTMLString(HomePage.html, baseURL: URL(string: "https://inicio.muse/"))
        }
        webViews[tab.id] = web
        return web
    }

    func navigate(_ input: String) {
        guard let url = AddressBar.resolve(input), tabs.indices.contains(active) else { return }
        navigationError = nil
        lastAttempt = url
        tabs[active].url = url
        // Mostra na barra o endereço de verdade que está sendo aberto
        // (ex.: 10.0.0.1 vira http://10.0.0.1), não o texto cru.
        address = url.absoluteString
        webView(for: tabs[active]).load(URLRequest(url: url))
    }

    func retryLastAttempt() {
        guard let url = lastAttempt, tabs.indices.contains(active) else { return }
        navigationError = nil
        webView(for: tabs[active]).load(URLRequest(url: url))
    }

    func newTab(url: URL? = nil) {
        tabs.append(Tab(url: url, isIncognito: incognito))
        active = tabs.count - 1
        address = url?.absoluteString ?? ""
    }

    func closeTab() {
        guard tabs.indices.contains(active) else { return }
        webViews[tabs[active].id] = nil
        tabs.remove(at: active)
        if tabs.isEmpty { tabs = [Tab(url: nil, isIncognito: incognito)] }
        active = min(active, tabs.count - 1)
    }

    func addFavorite() {
        guard tabs.indices.contains(active), let url = tabs[active].url else { return }
        let page = SavedPage(title: tabs[active].title, url: url.absoluteString)
        if !favorites.contains(where: { $0.url == page.url }) {
            favorites.append(page)
            save(favorites, "favorites")
        }
    }

    // MARK: WKNavigationDelegate
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url else { return }
        let index = tabs.firstIndex(where: { webViews[$0.id] === webView })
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
            if index == active {
                address = url.absoluteString
                navigationError = nil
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
        // Só avisa da guia que está na tela; guia de fundo não interrompe.
        guard tabs.indices.contains(active),
              webViews[tabs[active].id] === webView else { return }
        let failedURL = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? lastAttempt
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
        navigationError = message
        if let failedURL { address = failedURL.absoluteString }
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
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
            } else if (navigationAction.targetFrame?.isMainFrame ?? true)
                        && (navigationAction.navigationType == .linkActivated
                            || navigationAction.targetFrame == nil) {
                // Toque em link http/https (atalhos da tela inicial incluídos):
                // cancelar e carregar programaticamente na MESMA guia. Um toque
                // direto deixaria o iOS tratar como universal link e abrir o
                // app externo (Google, YouTube, Instagram...); o load
                // programático não dispara universal link e fica no navegador.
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

    // Câmera/microfone pedidos por um site: o sistema pergunta ao usuário
    // (as descrições de uso estão no Info.plist; sem elas o iOS derruba
    // o app na hora do pedido).
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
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
    private static var compiled: [WKContentRuleList] = []
    private static var compiling = false
    private static var waiting: [WeakWebView] = []
    private static let applied = NSMapTable<WKWebView, NSNumber>.weakToStrongObjects()

    private final class WeakWebView {
        weak var web: WKWebView?
        init(_ web: WKWebView) { self.web = web }
    }

    static func apply(to web: WKWebView) {
        // Nada pesado na abertura: se as listas já estão compiladas nesta
        // sessão, só anexa. A primeira compilação é assíncrona (abaixo),
        // nunca bloqueia a primeira tela.
        if !compiled.isEmpty {
            attach(compiled, to: web)
            return
        }
        waiting.append(WeakWebView(web))
        guard !compiling else { return }
        compiling = true
        loadNext(0)
    }

    static func setEnabled(_ enabled: Bool, on web: WKWebView) {
        if enabled {
            apply(to: web)
            web.reload()
        } else {
            applied.removeObject(forKey: web)
            web.configuration.userContentController.removeAllContentRuleLists()
            web.reload()
        }
    }

    private static func attach(_ lists: [WKContentRuleList], to web: WKWebView) {
        // Anexar a mesma lista duas vezes é desnecessário; controla por guia.
        guard applied.object(forKey: web) == nil else { return }
        applied.setObject(NSNumber(value: true), forKey: web)
        for list in lists { web.configuration.userContentController.add(list) }
    }

    private static func loadNext(_ index: Int) {
        guard index < files.count else {
            compiling = false
            let webs = waiting.compactMap(\.web); waiting = []
            for web in webs { attach(compiled, to: web) }
            return
        }
        let name = files[index]
        let identifier = "muse-\(name)-1.20.9"
        // 1) Cache do WebKit: listas compiladas em aberturas anteriores
        //    voltam sem reler os ~41 MB de JSON nem recompilar nada.
        //    (O identificador é o mesmo desde a 1.20.9 de propósito.)
        WKContentRuleListStore.default().lookUpContentRuleList(
            forIdentifier: identifier
        ) { list, _ in
            if let list {
                compiled.append(list)
                loadNext(index + 1)
                return
            }
            compile(name: name, identifier: identifier, index: index)
        }
    }

    private static func compile(name: String, identifier: String, index: Int) {
        // 2) Sem cache (primeira instalação): ler o JSON fora da thread
        //    principal e compilar de forma assíncrona, uma lista por vez.
        DispatchQueue.global(qos: .utility).async {
            let json = Bundle.main.path(forResource: name, ofType: "json")
                .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            DispatchQueue.main.async {
                guard let json else { loadNext(index + 1); return }
                WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: identifier, encodedContentRuleList: json
                ) { list, _ in
                    if let list { compiled.append(list) }
                    loadNext(index + 1)
                }
            }
        }
    }
}

enum HomePage {
    static let html = """
    <!doctype html><html><head><meta name='viewport' content='width=device-width,initial-scale=1'>
    <style>body{margin:0;font-family:-apple-system;background:linear-gradient(160deg,#1b1035,#0d2b3a);
    color:#fff;min-height:100vh;display:flex;flex-direction:column;align-items:center;padding:48px 20px;box-sizing:border-box}
    h1{font-size:34px;margin:0 0 4px}p{opacity:.75;margin:0 0 28px}
    .grid{display:grid;grid-template-columns:repeat(4,1fr);gap:14px;width:100%;max-width:480px}
    a{background:rgba(255,255,255,.14);border:1px solid rgba(255,255,255,.35);border-radius:20px;box-shadow:inset 0 1px 0 rgba(255,255,255,.45),0 8px 24px rgba(0,0,0,.25);backdrop-filter:blur(8px);
    padding:16px 4px;text-align:center;color:#fff;text-decoration:none;font-size:13px}
    a b{display:block;font-size:22px;margin-bottom:6px}</style></head><body>
    <h1>Muse Browser</h1><p>1.20.13 · rápido e sem anúncios</p><div class='grid'>
    <a href='https://www.google.com'><b>G</b>Google</a>
    <a href='https://www.youtube.com'><b>▶</b>YouTube</a>
    <a href='https://tudodbom.varejofacil.com'><b>V</b>Varejo Fácil</a>
    <a href='https://web.whatsapp.com'><b>W</b>WhatsApp</a>
    <a href='https://www.instagram.com'><b>I</b>Instagram</a>
    <a href='https://github.com'><b>GH</b>GitHub</a>
    <a href='https://www.amazon.com.br'><b>a</b>Amazon</a>
    <a href='https://shopee.com.br'><b>S</b>Shopee</a>
    </div></body></html>
    """
}

struct WebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct BrowserView: View {
    @StateObject private var model = BrowserModel()
    @State private var sheet: SheetKind?
    enum SheetKind: Identifiable {
        case tabs, favorites, history, downloads
        var id: Int { hashValue }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            WebViewRepresentable(webView: model.webView(for: model.tabs[model.active]))
                .id(model.tabs[model.active].id)
                .ignoresSafeArea(edges: .bottom)

            // Aviso de erro de navegação (topo), com tentar de novo.
            if let message = model.navigationError {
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
                        Button { model.navigationError = nil } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                    }
                    .padding(14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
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
            VStack(spacing: 6) {
                HStack(spacing: 8) {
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
                        .onSubmit { model.navigate(model.address) }
                    Button { model.webView(for: model.tabs[model.active]).reload() } label: {
                        Image(systemName: "arrow.clockwise").font(.subheadline)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                // Deslizar na barra troca de guia.
                .gesture(DragGesture(minimumDistance: 40).onEnded { value in
                    if value.translation.width < -40, model.active + 1 < model.tabs.count {
                        model.active += 1
                        model.address = model.tabs[model.active].url?.absoluteString ?? ""
                    } else if value.translation.width > 40, model.active > 0 {
                        model.active -= 1
                        model.address = model.tabs[model.active].url?.absoluteString ?? ""
                    }
                })

                HStack {
                    Button { model.webView(for: model.tabs[model.active]).goBack() } label: {
                        Image(systemName: "chevron.left")
                    }
                    Spacer()
                    Button { model.webView(for: model.tabs[model.active]).goForward() } label: {
                        Image(systemName: "chevron.right")
                    }
                    Spacer()
                    Button { model.newTab() } label: { Image(systemName: "plus") }
                    Spacer()
                    Button { sheet = .tabs } label: {
                        ZStack {
                            Image(systemName: "square.on.square")
                            Text("\(model.tabs.count)").font(.caption2).offset(y: 1)
                        }
                    }
                    Spacer()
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
                        Button("Limpar dados de navegação", role: .destructive) {
                            model.clearBrowsingData()
                        }
                        if let url = model.tabs[model.active].url {
                            ShareLink("Compartilhar página", item: url)
                        }
                        if model.safeMode {
                            Text("Modo seguro: bloqueador pausado nesta abertura")
                        }
                        Text("Muse Browser 1.20.13")
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
                .font(.title3)
                .padding(.horizontal, 22).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .foregroundColor(.primary)
        }
        .alert(model.pendingExternal?.scheme == "tel" ? "Ligar para este número?"
               : model.pendingExternal?.scheme == "mailto" ? "Enviar e-mail?"
               : "Abrir fora do Muse Browser?",
               isPresented: Binding(get: { model.pendingExternal != nil },
                                    set: { if !$0 { model.pendingExternal = nil } })) {
            Button("Cancelar", role: .cancel) { model.pendingExternal = nil }
            Button("Abrir") {
                if let url = model.pendingExternal {
                    UIApplication.shared.open(url)
                }
                model.pendingExternal = nil
            }
        } message: {
            Text(model.pendingExternal?.absoluteString ?? "")
        }
        .sheet(item: $sheet) { kind in
            NavigationView {
                Group {
                    switch kind {
                    case .tabs:
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                                      spacing: 14) {
                                ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                                    Button {
                                        model.active = index
                                        model.address = tab.url?.absoluteString ?? ""
                                        sheet = nil
                                    } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack {
                                                Image(systemName: tab.isIncognito ? "eye.slash" : "globe")
                                                Spacer()
                                                if index == model.active {
                                                    Image(systemName: "checkmark.circle.fill")
                                                }
                                            }
                                            Text(tab.title).lineLimit(2)
                                                .font(.subheadline).bold()
                                            Text(tab.url?.host ?? "Página inicial")
                                                .font(.caption).foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                                        .padding(12)
                                        .background(.ultraThinMaterial,
                                                    in: RoundedRectangle(cornerRadius: 18))
                                        .overlay(RoundedRectangle(cornerRadius: 18)
                                            .stroke(index == model.active ? Color.accentColor
                                                    : Color.white.opacity(0.25), lineWidth: 1.5))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding()
                            HStack {
                                Button("＋ Nova guia") { model.newTab(); sheet = nil }
                                Spacer()
                                Button("Fechar guia atual", role: .destructive) {
                                    model.closeTab(); sheet = nil
                                }
                            }
                            .padding(.horizontal)
                        }
                    case .favorites:
                        pageList(model.favorites)
                    case .history:
                        pageList(model.history)
                    case .downloads:
                        List(model.downloads) { item in
                            VStack(alignment: .leading) {
                                Text(item.name)
                                Text(item.failed ? "Falhou" : item.done ? "Concluído" : "Baixando…")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                .navigationTitle(title(for: kind))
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

    private func pageList(_ pages: [SavedPage]) -> some View {
        List(pages) { page in
            Button(page.title) {
                if let url = URL(string: page.url) { model.newTab(url: url) }
                sheet = nil
            }
        }
    }
}
