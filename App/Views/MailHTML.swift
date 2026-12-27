import SwiftUI
import WebKit

struct MailHTML: Equatable {
    let fragment: String
    private let links: [String]

    init?(_ fields: Fields) {
        guard let fragment = fields["fragment"] as? String, !fragment.isEmpty,
              let links = fields["links"] as? [String] else { return nil }
        self.fragment = fragment
        self.links = links
    }

    func destination(for placeholder: URL) -> URL? {
        guard placeholder.scheme == "solidmailer-link", placeholder.host == "open",
              let index = Int(placeholder.lastPathComponent), links.indices.contains(index) else { return nil }
        let raw = links[index]
        guard raw.safeHeader, !raw.contains("\\"),
              let url = URL(string:raw,encodingInvalidCharacters:false),
              ["https","http"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.host?.isEmpty == false else { return nil }
        return url
    }

    func document(dark: Bool, pointSize: Int) -> String {
        """
        <!doctype html><html><head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        html,body { margin:0; padding:0; background:transparent; color:\(dark ? "#f5f8f6" : "#182321");
          font:\(pointSize)px/1.53 -apple-system,sans-serif; -webkit-text-size-adjust:none; overflow-wrap:anywhere; }
        body>:first-child { margin-top:0 } body>:last-child { margin-bottom:0 }
        p,blockquote,pre,ol,ul,table { margin:0 0 .95em }
        a { color:\(dark ? "#75e8c7" : "#076451"); text-underline-offset:.14em }
        h1,h2,h3,h4,h5,h6 { line-height:1.24; margin:.9em 0 .45em } h1{font-size:1.46em} h2{font-size:1.27em}
        table { border-collapse:collapse; max-width:100%; display:block; overflow-x:auto }
        td,th { text-align:start; vertical-align:top; border-bottom:1px solid #85999466; padding:.35em }
        pre,code { font: .9em/1.5 ui-monospace,monospace; white-space:pre-wrap }
        ul,ol { padding-inline-start:1.35em }
        blockquote { border-inline-start:3px solid #479785; padding-inline-start:1em; color:\(dark ? "#c0cdc9" : "#505d5a") }
        hr { border:0; border-top:1px solid #85999466 }
        </style></head><body dir="auto">\(fragment)</body></html>
        """
    }
}

// One nonpersistent, script-free local document. Never let a navigation replace
// the message, and never let previews make an implicit request to a sender.
struct FormattedMail: View {
    let html: MailHTML
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo:.body) private var pointSize: CGFloat = 17
    @State private var height: CGFloat = 1
    @State private var link: URL?
    @Binding var plain: Bool

    var body: some View {
        let source = html.document(dark:scheme == .dark,pointSize:Int(pointSize.rounded()))
        LocalMailView(source:source,height:$height,onLink:{ link = html.destination(for:$0) },failed:{ plain = true })
            .frame(height:height)
            .accessibilityIdentifier("formatted-mail")
            .alert("Open link?",isPresented:Binding(get:{ link != nil },set:{ if !$0 { link = nil } }),
                   presenting:link) { url in
                Button("Open in browser") { openURL(url) }
                Button("Cancel",role:.cancel) {}
            } message: { url in Text(verbatim:url.absoluteString) }
    }
}

private struct LocalMailView: UIViewRepresentable {
    let source: String
    @Binding var height: CGFloat
    let onLink: (URL) -> Void
    let failed: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.dataDetectorTypes = []
        let web = WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.isScrollEnabled = false
        web.allowsLinkPreview = false
        context.coordinator.size = web.scrollView.observe(\.contentSize,options:.new) { [weak coordinator = context.coordinator] _, change in
            guard let value = change.newValue?.height else { return }
            DispatchQueue.main.async { coordinator?.resize(value) }
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard coordinator.loaded != source else { return }
        coordinator.loaded = source
        web.loadHTMLString(source,baseURL:nil)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.size?.invalidate()
        web.navigationDelegate = nil
        web.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: LocalMailView
        var size: NSKeyValueObservation?
        var loaded: String?
        init(_ view: LocalMailView) { parent = view }

        func resize(_ height: CGFloat) {
            guard height.isFinite, height > 0 else { return }
            if height > 60000 { parent.failed() }
            else if parent.height != ceil(height) { parent.height = ceil(height) }
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .other, action.targetFrame?.isMainFrame == true,
               action.request.url?.absoluteString == "about:blank" {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, let url = action.request.url { parent.onLink(url) }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            resize(webView.scrollView.contentSize.height)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { parent.failed() }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { parent.failed() }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { parent.failed() }
    }
}
