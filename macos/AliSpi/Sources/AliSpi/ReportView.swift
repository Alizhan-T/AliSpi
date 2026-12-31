import AppKit
import SwiftUI
import WebKit

/// The report inside AliSpi: a link opens the site at the passage the find was taken for, and one button leads back to the same place.
@MainActor
final class ReportController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    @Published private(set) var isAtReport = true
    @Published private(set) var canGoBack = false
    @Published private(set) var isLoading = false
    @Published private(set) var address = ""
    @Published private(set) var failed = false
    @Published private(set) var savedPDF: URL?
    @Published private(set) var isSavingPDF = false

    let webView: WKWebView
    private var report: URL?
    private var folder: URL?
    private var passage = ""
    private var watchers: [NSKeyValueObservation] = []
    private var asked: URL?

    override init() {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()  // like a private window: no cookies or history are kept
        setup.mediaTypesRequiringUserActionForPlayback = .all
        webView = WKWebView(frame: .zero, configuration: setup)
        super.init()
        setup.userContentController.add(WeakHandler(self), name: "alispi")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        watchers = [
            webView.observe(\.canGoBack) { [weak self] _, _ in Task { @MainActor in self?.look() } },
            webView.observe(\.isLoading) { [weak self] _, _ in Task { @MainActor in self?.look() } },
            webView.observe(\.url) { [weak self] _, _ in Task { @MainActor in self?.look() } },
        ]
    }

    func open(_ path: String) {
        let file = URL(fileURLWithPath: path)
        guard file != report, FileManager.default.fileExists(atPath: path) else { return }
        report = file
        folder = file.deletingLastPathComponent()
        savedPDF = nil
        failed = false
        webView.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
    }

    private func look() {
        canGoBack = webView.canGoBack
        isLoading = webView.isLoading
        let url = webView.url ?? asked
        isAtReport = url == nil || url?.isFileURL == true && url?.lastPathComponent == report?.lastPathComponent
        address = url?.isFileURL == true ? (url?.lastPathComponent ?? "") : (url?.absoluteString ?? "")
    }

    func goBack() { failed = false; webView.goBack() }

    /// The page in history, not a new copy of it: the reader comes back to the line that was left.
    func backToReport() {
        failed = false
        if let place = webView.backForwardList.backList.last(where: { $0.url.isFileURL && $0.url.lastPathComponent == report?.lastPathComponent }) {
            webView.go(to: place)
        } else if let report, let folder {
            webView.loadFileURL(report, allowingReadAccessTo: folder)
        }
    }

    func openInBrowser() {
        if let url = failed ? asked : webView.url { NSWorkspace.shared.open(url) }
    }

    // MARK: PDF

    func savePDF() {
        guard isAtReport, let folder, let window = webView.window, !isSavingPDF else { return }
        let target = folder.appendingPathComponent(TargetLang.say("Отчёт.pdf", "Report.pdf"))
        let info = NSPrintInfo(dictionary: [.jobDisposition: NSPrintInfo.JobDisposition.save, .jobSavingURL: target])
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (42, 42, 36, 36)
        let job = webView.printOperation(with: info)
        job.showsPrintPanel = false
        job.showsProgressPanel = false
        job.view?.frame = NSRect(origin: .zero, size: info.paperSize)
        isSavingPDF = true
        job.runModal(for: window, delegate: self, didRun: #selector(printed(_:success:context:)), contextInfo: nil)
    }

    @objc private func printed(_ job: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) {
        isSavingPDF = false
        savedPDF = success ? job.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] as? URL : nil
    }

    // MARK: Going by links

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only the report itself may talk to the app; a site opened from it has the same window but not this right
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL == true, let said = message.body as? [String: Any] else { return }
        passage = said["passage"] as? String ?? ""
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        guard action.targetFrame?.isMainFrame != false else { return decisionHandler(url.isFileURL ? .cancel : .allow) }
        if url.isFileURL {
            guard let folder, url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/") else { return decisionHandler(.cancel) }
            if ["html", "pdf"].contains(url.pathExtension.lowercased()) { return decisionHandler(.allow) }
            NSWorkspace.shared.activateFileViewerSelecting([url])  // texts and archives: shown in Finder, nothing is started
            return decisionHandler(.cancel)
        }
        guard ["http", "https", "about"].contains(url.scheme?.lowercased() ?? "") else { return decisionHandler(.cancel) }
        asked = url
        failed = false
        if action.navigationType == .linkActivated && action.sourceFrame.request.url?.isFileURL != true { passage = "" }  // the reader goes on from site to site
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith setup: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { webView.load(action.request) }
        return nil  // links that want a new window open here
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        look()
        if webView.url?.isFileURL != true { showPassage() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { note(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { note(error) }

    private func note(_ error: Error) {
        let e = error as NSError
        if e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        failed = true
    }

    /// Finds the paragraph that shares the most words with the passage, brings it to the middle and marks it.
    private func showPassage() {
        var known: Set<String> = []
        let all = passage.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let words = Array(all.filter { $0.count > 3 && known.insert($0).inserted }.prefix(60))
        guard words.count > 2, let page = webView.url, let list = (try? JSONEncoder().encode(words)).flatMap({ String(data: $0, encoding: .utf8) }) else { return }
        let js = """
        (() => {
          const words = \(list);
          let best = null, most = 0;
          for (const el of document.querySelectorAll('p, li, h1, h2, h3, blockquote, pre, td, dd')) {
            if (el.closest('nav, header, footer, aside')) continue;
            const r = el.getBoundingClientRect();
            if (r.width < 100 || r.height < 12 || r.height > 900) continue;
            const text = el.innerText.toLowerCase();
            const hits = words.reduce((n, w, i) => n + (text.includes(w) ? (i < 10 ? 3 : 1) : 0), 0) - text.length / 4000;  // the beginning says more
            if (hits > most) { most = hits; best = el; }
          }
          if (!best || most < Math.max(2, words.length * 0.25)) return false;
          if (document.querySelector('.alispi-passage')) return true;
          best.classList.add('alispi-passage');
          best.style.setProperty('background-color', 'rgba(255, 214, 64, 0.38)', 'important');
          best.style.setProperty('box-shadow', '0 0 0 5px rgba(255, 214, 64, 0.38)', 'important');
          best.style.setProperty('border-radius', '3px', 'important');
          best.scrollIntoView({ behavior: 'smooth', block: 'center' });
          return true;
        })()
        """
        Task { @MainActor in
            for wait in [0.2, 1.2, 2.5] {  // some pages write their text a moment later
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard webView.url == page else { return }
                if (try? await webView.evaluateJavaScript(js)) as? Bool == true { return }
            }
        }
    }
}

/// The web view keeps its handler for good, and the controller keeps the web view: without this they would never leave memory.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var owner: ReportController?
    init(_ owner: ReportController) { self.owner = owner }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { owner?.userContentController(controller, didReceive: message) }
    }
}

struct ReportView: View {
    @ObservedObject var report: ReportController
    let path: String
    let ru: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if report.isAtReport && !report.failed {
                    Text(ru ? "Отчёт" : "Report").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if let pdf = report.savedPDF {
                        Button(ru ? "PDF сохранён, показать" : "PDF saved, show it") { NSWorkspace.shared.activateFileViewerSelecting([pdf]) }
                    } else {
                        Button(ru ? "Сохранить PDF" : "Save as PDF") { report.savePDF() }.disabled(report.isSavingPDF)
                    }
                } else {
                    Button { report.backToReport() } label: { Label(ru ? "К отчёту" : "Back to the report", systemImage: "chevron.left") }
                        .keyboardShortcut("[", modifiers: .command)
                    Button { report.goBack() } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(!report.canGoBack)
                        .help(ru ? "На страницу назад" : "One page back")
                    Text(report.address.replacingOccurrences(of: "https://", with: ""))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if report.isLoading { ProgressView().controlSize(.small) }
                    Spacer()
                }
                Button(ru ? "Открыть в браузере" : "Open in browser") { report.openInBrowser() }
            }
            .controlSize(.regular)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(red: 0.15, green: 0.165, blue: 0.21))

            if report.failed {
                Text(ru ? "Сайт не открылся здесь. Попробуй «Открыть в браузере»: там могут быть твой вход и VPN." : "The site did not open here. Try “Open in browser”: your sign-in and VPN may be there.")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.42, green: 0.24, blue: 0))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color(red: 1, green: 0.90, blue: 0.70))
            }
            ReportSurface(view: report.webView)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.9))
        .onAppear { report.open(path) }
        .onChange(of: path) { _, new in report.open(new) }
    }
}

private struct ReportSurface: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
