import UIKit
import WebKit

/// Full-screen WKWebView hosting the bundled "مشغّلي" interface (Web/index.html).
/// The app is a player for the user's own licensed IPTV subscription: the web UI
/// asks this native bridge to fetch the provider URL the user entered (Xtream
/// player_api.php or an M3U playlist) because WKWebView fetch is blocked by CORS
/// and mixed-content rules for many providers. Credentials are only ever sent to
/// the provider host the user typed, and are never stored natively.
final class ViewController: UIViewController, WKScriptMessageHandler {
    private var webView: WKWebView!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.04, green: 0.08, blue: 0.13, alpha: 1) // calm navy

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(self, name: "mshghali")

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        view.addSubview(webView)

        let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")
            ?? Bundle.main.url(forResource: "index", withExtension: "html")
        if let url {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        switch type {
        case "haptic":
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case "fetch":
            guard let id = body["id"] as? String,
                  let urlString = body["url"] as? String,
                  let url = URL(string: urlString),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                if let id = body["id"] as? String {
                    deliver(id: id, ok: false, status: 0, text: "رابط غير صالح")
                }
                return
            }
            fetch(id: id, url: url)
        default:
            break
        }
    }

    private func fetch(id: String, url: URL) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 55
        request.setValue("Mshghali/1.0.1 (iOS)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.deliver(id: id, ok: false, status: 0,
                                 text: "تعذّر الاتصال بالمزوّد: \(error.localizedDescription)")
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let text = data.flatMap { String(data: $0, encoding: .utf8) }
                    ?? data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                if (200..<300).contains(status) {
                    self.deliver(id: id, ok: true, status: status, text: text)
                } else {
                    self.deliver(id: id, ok: false, status: status,
                                 text: "ردّ خادم المزوّد بخطأ \(status) — تحقق من الرابط وبيانات الدخول")
                }
            }
        }.resume()
    }

    /// Sends the response text back to the web UI in chunks so very large
    /// M3U playlists do not hit evaluateJavaScript string limits.
    private func deliver(id: String, ok: Bool, status: Int, text: String) {
        let chunkSize = 200_000
        let chars = Array(text)
        let total = max(1, (chars.count + chunkSize - 1) / chunkSize)
        for part in 0..<total {
            let slice = String(chars[(part * chunkSize)..<min(chars.count, (part + 1) * chunkSize)])
            let args: [Any] = [id, ok, status, slice, part, total]
            guard let data = try? JSONSerialization.data(withJSONObject: args),
                  let json = String(data: data, encoding: .utf8) else { continue }
            webView.evaluateJavaScript("window.__nativeFetchResult(...\(json))", completionHandler: nil)
        }
    }
}
