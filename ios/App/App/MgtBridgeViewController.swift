import UIKit
import WebKit
import Capacitor

/// Routes `mgtakip://` URLs into the active WebView (or buffers them until page load).
final class MgtBridgeRouter {
    static let shared = MgtBridgeRouter()

    weak var bridgeViewController: MgtBridgeViewController?
    private var pendingVoice: String?
    private var pendingWidget: (vin: String, command: String)?
    private var pendingRoute: String?

    func handle(url: URL) {
        guard url.scheme?.lowercased() == "mgtakip" else { return }
        let host = (url.host ?? "").lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = comps?.queryItems ?? []
        let param: (String) -> String? = { name in
            query.first(where: { $0.name == name })?.value
        }

        if host == "voice" {
            let cmd = param("command") ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !cmd.isEmpty {
                pendingVoice = cmd
                flush()
            }
        } else if host == "widget" {
            if let vin = param("vin"), let cmd = param("command"), !cmd.isEmpty {
                pendingWidget = (vin, cmd)
                flush()
            }
        } else if host == "open" {
            let path = param("path") ?? "/"
            pendingRoute = path
            flush()
        }
    }

    func flush() {
        guard let vc = bridgeViewController, vc.isWebReady, let webView = vc.webView else { return }

        if let voice = pendingVoice {
            pendingVoice = nil
            let escaped = Self.jsString(voice)
            let script = "(function(){var t=\(escaped);if(window.mgtVoiceCommand){window.mgtVoiceCommand(t);}else{window.__mgtPendingVoice=t;}})()"
            DispatchQueue.main.async { webView.evaluateJavaScript(script, completionHandler: nil) }
        }
        if let widget = pendingWidget {
            pendingWidget = nil
            let vinEsc = Self.jsString(widget.vin)
            let cmdEsc = Self.jsString(widget.command)
            let script = "window.mgtWidgetCommand && window.mgtWidgetCommand(\(vinEsc),\(cmdEsc))"
            DispatchQueue.main.async { webView.evaluateJavaScript(script, completionHandler: nil) }
        }
        if let route = pendingRoute {
            pendingRoute = nil
            let routeEsc = Self.jsString(route)
            let script = "window.mgtOpenRoute && window.mgtOpenRoute(\(routeEsc))"
            DispatchQueue.main.async { webView.evaluateJavaScript(script, completionHandler: nil) }
        }
    }

    private static func jsString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let encoded = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return encoded
    }
}

final class MgtBridgeViewController: CAPBridgeViewController, UIGestureRecognizerDelegate {
    private(set) var isWebReady = false
    private let bgColor = UIColor(red: 7 / 255.0, green: 10 / 255.0, blue: 15 / 255.0, alpha: 1.0)

    override var preferredStatusBarStyle: UIStatusBarStyle {
        .lightContent
    }

    override func capacitorDidLoad() {
        super.capacitorDidLoad()
        bridge?.registerPluginInstance(MgtLocalDbPlugin())
        bridge?.registerPluginInstance(MgtSecureStorePlugin())
        bridge?.registerPluginInstance(MgtExternalPlugin())
        bridge?.registerPluginInstance(MgtBackgroundPlugin())
        bridge?.registerPluginInstance(MgtWidgetPlugin())
        bridge?.registerPluginInstance(MgtVoicePlugin())
        bridge?.registerPluginInstance(MgtHapticsPlugin())
        bridge?.registerPluginInstance(MgtNotificationsPlugin())
        bridge?.registerPluginInstance(MgtLocationPlugin())

        webView?.configuration.userContentController.addUserScript(
            WKUserScript(
                source: """
                (function(){
                  var s = document.getElementById('mgt-native-style') || document.createElement('style');
                  s.id = 'mgt-native-style';
                  s.textContent = '*{-webkit-tap-highlight-color:transparent !important;} html,body{background:#070a0f;}';
                  document.documentElement.appendChild(s);
                })();
                """,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = bgColor
        MgtBridgeRouter.shared.bridgeViewController = self

        if let webView {
            webView.isOpaque = false
            webView.backgroundColor = bgColor
            webView.scrollView.backgroundColor = bgColor
            webView.scrollView.bounces = false
            webView.scrollView.showsVerticalScrollIndicator = false
            webView.scrollView.showsHorizontalScrollIndicator = false
            webView.allowsBackForwardNavigationGestures = false
            webView.allowsLinkPreview = false
        }

        let edgePan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgeBack(_:)))
        edgePan.edges = .left
        edgePan.delegate = self
        view.addGestureRecognizer(edgePan)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isWebReady = true
        setNeedsStatusBarAppearanceUpdate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            MgtBridgeRouter.shared.flush()
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc private func handleEdgeBack(_ recognizer: UIScreenEdgePanGestureRecognizer) {
        guard recognizer.state == .recognized, let webView else { return }
        webView.evaluateJavaScript(
            "(function(){try{return !!(window.mgtHandleBack&&window.mgtHandleBack());}catch(e){return false;}})()"
        ) { result, _ in
            if let handled = result as? Bool, handled {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
    }
}
