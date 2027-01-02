import SwiftUI
import UIKit
import WebKit
import CryptoKit
import UniformTypeIdentifiers

private enum ModelFile {
    static let url = URL.applicationSupportDirectory.appending(path: "Vehicle/MG4.mg4")
    static func checked(_ source: URL) throws -> Data {
        let approved = [
            2_098_046: "bc42e5698689d6e39e7438db2f903a9670bca1d02053624e7c0a5a2293bf95bd",
            3_517_912: "ca9d2fa14671a5f79687dd099c8ac6486343746b8d40cfe6e4e169c276913b66"
        ]
        guard let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              let expected = approved[size] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try Data(contentsOf: source)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == expected else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }
}

struct MgtVehicleAppearance: View {
    @Environment(MgtAppStore.self) private var store
    @AppStorage("vehicleHD") private var hd = false
    @AppStorage("vehicle3D") private var enabled = false
    @AppStorage("vehiclePaint") private var paint = "#101115"
    @AppStorage("vehicleRims") private var rims = 0
    @State private var importing = false
    @State private var installed = FileManager.default.fileExists(atPath: ModelFile.url.path)
    @State private var failed = false
    private let paints = ["Buz mavisi", "Beyaz", "Gri", "Siyah", "Kırmızı", "Turuncu", "Mavi", "Yeşil"]
    private let colors = ["#c4cfdf", "#f3f3ef", "#69707c", "#101115", "#be1327", "#f06313", "#195dd4", "#39775d"]

    var body: some View {
        Form {
            if installed {
                Toggle(hd ? "3D görünümü kullan (HD)" : "3D görünümü kullan", isOn: $enabled)
                if enabled {
                    VehiclePanel(page: .home, sample: store.currentSample) {
                        Image("mg4_hero").resizable().scaledToFit()
                    }
                    Picker("Gövde rengi", selection: $paint) {
                        ForEach(colors.indices, id: \.self) { i in
                            Text(paints[i]).tag(colors[i])
                        }
                    }
                    Picker("Jant", selection: $rims) {
                        Text("Orijinal").tag(0)
                        Text("Aero").tag(1)
                        Text("Grafit").tag(2)
                    }.pickerStyle(.segmented)
                    Text("Döndürmek için sürükle, yakınlaştırmak için iki parmağını aç. Çift dokunarak başlangıç açısına dön.").font(.footnote)
                }
            }
            Section {
                Button("MG4 modelini içe aktar") { importing = true }
            } footer: {
                Text("MG4-Luxury-HD.mg4 veya MG4-Luxury.mg4 dosyasını seç. Model bu cihazda saklanır. Ana sayfada ve şarj ekranında özel fotoğrafın önceliklidir. Batarya ve klima görselleri temsilidir.")
            }
        }
        .navigationTitle("3D araç görünümü")
        .onAppear { if paint == "#191b22" { paint = "#101115" } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            guard case let .success(source) = result else { return }
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            do {
                let data = try ModelFile.checked(source)
                try FileManager.default.createDirectory(at: ModelFile.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: ModelFile.url, options: .atomic)
                installed = true
                hd = data.count == 3_517_912
                enabled = true
            } catch { failed = true }
        }
        .alert("Model yüklenemedi", isPresented: $failed) {
            Button("Tamam", role: .cancel) {}
        } message: { Text("Seçtiğin MG4 modelinin tam olarak indirildiğini kontrol et.") }
    }
}

enum VehiclePage: String { case home, control, climate, charge, battery }

// Send only display state to the isolated, local renderer.
private struct SceneState: Encodable, Equatable {
    let page: String
    let color: String
    let wheels: Int
    let heat: [Int]
    let charging, plugged: Bool
    let kind: String
    let climate, warm, reduce, active: Bool
    let soc: Double?
}

struct VehiclePanel<Fallback: View>: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("vehicleHD") private var hd = false
    @AppStorage("vehicle3D") private var enabled = false
    @AppStorage("vehiclePaint") private var paint = "#101115"
    @AppStorage("vehicleRims") private var rims = 0
    @State private var visible = false
    @EnvironmentObject private var renderer: VehicleRenderer
    private var ready: Bool { renderer.status == .ready }
    @State private var showExterior = false
    private var battery: Bool { page == .charge && !showExterior && sample?.soc != nil }
    let page: VehiclePage
    let sample: MgtSample?
    var climateControls: AnyView? = nil
    @ViewBuilder var fallback: () -> Fallback

    private var state: SceneState {
        let charging = sample?.isCharging == true
        let ac = [1,2,3].contains(sample?.chargeCode ?? -1)
        let kind = sample?.isDcCharge == true ? "dc" : ac ? "ac" : ""
        let target = sample?.hvacSetpointC ?? Double(store.targetClimateTemp)
        return SceneState(page: (battery ? VehiclePage.battery : page).rawValue,
            color: paint, wheels: rims,
            heat: [sample?.seatHeatLeft ?? 0, sample?.seatHeatRight ?? 0, sample?.steeringHeat ?? 0],
            charging: charging, plugged: charging || sample?.gunConnected == 1, kind: kind,
            climate: sample?.climateOn == 1, warm: target > (sample?.intTempC ?? target),
            reduce: reduce, active: phase == .active, soc: sample?.soc)
    }

    var body: some View {
        Group {
            if enabled && (store.currentVehicle?.isMg4Series == true || store.currentVehicle?.isDemo == true) {
                ZStack {
                    Color.black
                    if visible {
                        VehicleCanvas(renderer: renderer, state: state, hd: hd)
                            .id(hd)
                            .allowsHitTesting(ready && page != .climate)
                            .accessibilityHidden(true)
                    }
                    if renderer.status == .failed { fallback() }
                }
                .frame(maxWidth: .infinity)
                .frame(height: page == .control ? 370 : page == .climate ? 300 : 205)
                .overlay(alignment: .topTrailing) {
                    if ready && page == .charge && sample?.soc != nil {
                        Button {
                            showExterior.toggle()
                        } label: {
                            Image(systemName: battery ? "car.fill" : "battery.100")
                                .frame(width: 44, height: 44).background(.thinMaterial, in: Circle())
                        }.buttonStyle(.plain)
                        .accessibilityLabel(battery ? "Araca dön" : "Batarya doluluğunu göster")
                    }
                }
                .padding(.bottom, renderer.status != .failed && climateControls != nil ? 60 : 0)
                .overlay(alignment: .bottom) { if renderer.status != .failed { climateControls } }
                .onAppear { visible = true }
                .onDisappear { visible = false; showExterior = false }
            } else { fallback() }
        }
    }
}

// Each navigation destination owns a lightweight host. The window owns one
// renderer, so switching panels never decodes the same mesh a second time.
private struct VehicleCanvas: UIViewRepresentable {
    let renderer: VehicleRenderer
    let state: SceneState
    let hd: Bool

    func makeUIView(context: Context) -> VehicleHost {
        let host = VehicleHost()
        // Only touches originating on the interactive canvas take priority.
        let orbit = VehiclePan(target: nil, action: nil)
        orbit.cancelsTouchesInView = false
        orbit.delaysTouchesBegan = false
        orbit.delaysTouchesEnded = false
        orbit.delegate = host
        host.addGestureRecognizer(orbit)
        host.renderer = renderer
        renderer.attach(host, state: state, hd: hd)
        return host
    }

    func updateUIView(_ host: VehicleHost, context: Context) {
        renderer.update(host, state: state)
    }

    static func dismantleUIView(_ host: VehicleHost, coordinator: ()) {
        host.renderer?.detach(host)
    }
}

private final class VehiclePan: UIPanGestureRecognizer {
    func isPageScroll(_ other: UIGestureRecognizer) -> Bool {
        guard let outer = other.view as? UIScrollView, let view else { return false }
        return other === outer.panGestureRecognizer && view.isDescendant(of: outer)
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool {
        isPageScroll(other)
    }

    override func canBePrevented(by other: UIGestureRecognizer) -> Bool {
        other is UIScreenEdgePanGestureRecognizer
    }
}

private final class VehicleHost: UIView, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        (gestureRecognizer as? VehiclePan)?.isPageScroll(other) == true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // WKWebView continues to deliver the raw pointer stream, including pinch.
        other.view?.isDescendant(of: self) == true
    }

    weak var renderer: VehicleRenderer?
    weak var previous: VehicleHost?
    var state: SceneState?
    var still: UIView?
}

@MainActor
final class VehicleRenderer: NSObject, ObservableObject, WKNavigationDelegate {
    enum Status { case loading, ready, failed }
    @Published private(set) var status: Status = .loading
    private weak var owner: VehicleHost?
    private var web: WKWebView?
    private var loaded = false
    private var sent: SceneState?
    private var modelHD: Bool?
    private var timeout: Task<Void, Never>?

    // WKUserContentController retains its handlers. Keep the reverse link weak.
    @MainActor private final class Messages: NSObject, WKScriptMessageHandler {
        weak var renderer: VehicleRenderer?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let renderer, let view = message.webView, renderer.web === view else { return }
            renderer.timeout?.cancel()
            renderer.status = message.name == "vehicleReady" ? .ready : .failed
        }
    }

    fileprivate func attach(_ host: VehicleHost, state: SceneState, hd: Bool) {
        host.state = state
        if modelHD != hd || status == .failed {
            discard()
            modelHD = hd
        }
        if let previous = owner, let web, status == .ready {
            // Keep the outgoing native transition populated with the last
            // rendered frame, never the unrelated catalog illustration.
            if let still = web.snapshotView(afterScreenUpdates: false) {
                still.frame = previous.bounds
                still.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                previous.addSubview(still)
                previous.still = still
            }
            host.previous = previous
        }
        owner = host
        if web == nil { load() }
        mount(host)
    }

    private func mount(_ host: VehicleHost) {
        guard let web, let state = host.state else { return }
        host.still?.removeFromSuperview()
        host.still = nil
        web.frame = host.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(web)
        update(host, state: state)
    }

    fileprivate func detach(_ host: VehicleHost) {
        host.still?.removeFromSuperview()
        host.still = nil
        host.state = nil
        guard owner === host else { return }
        // A cancelled back gesture can restore the previous visible host.
        if let previous = host.previous, previous.state != nil {
            owner = previous
            mount(previous)
            return
        }
        owner = nil
        sent = nil
        web?.evaluateJavaScript("window.mgPause?.()", completionHandler: nil)
        web?.removeFromSuperview()
    }

    private func load() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let messages = Messages()
        messages.renderer = self
        for name in ["vehicleReady", "vehicleError"] {
            config.userContentController.add(messages, name: name)
        }
        let view = WKWebView(frame: .zero, configuration: config)
        web = view
        view.navigationDelegate = self
        view.scrollView.isScrollEnabled = false
        view.scrollView.pinchGestureRecognizer?.isEnabled = false
        view.isOpaque = false
        view.backgroundColor = .black
        timeout = Task { @MainActor [weak self, weak view] in
            guard let view, self?.web === view, !Task.isCancelled else { return }
            self?.status = .loading
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            if self?.web === view && self?.owner != nil && self?.status == .loading {
                self?.status = .failed
            }
        }
        if let file = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "public/vehicle") {
            view.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard web === webView else { return }
        Task { @MainActor [weak self, weak webView] in
            let encoded = await Task.detached(priority: .userInitiated) {
                try? ModelFile.checked(ModelFile.url).base64EncodedString()
            }.value
            guard let self, let webView, self.web === webView else { return }
            guard let encoded else { self.status = .failed; return }
            webView.callAsyncJavaScript("window.mgLoad(encoded)", arguments: ["encoded": encoded],
                                       in: nil, in: .page) { [weak self, weak webView] result in
                guard let self, let webView, self.web === webView else { return }
                guard case .success = result else { self.status = .failed; return }
                self.loaded = true
                if let host = self.owner, let state = host.state {
                    self.update(host, state: state)
                }
            }
        }
    }

    fileprivate func update(_ host: VehicleHost, state: SceneState) {
        host.state = state
        guard owner === host, loaded, let web, sent != state,
              let data = try? JSONEncoder().encode(state),
              let value = try? JSONSerialization.jsonObject(with: data) else { return }
        sent = state
        web.callAsyncJavaScript("window.mgSet(value)", arguments: ["value": value],
                                in: nil, in: .page) { [weak self, weak web] result in
            guard let self, let web, self.web === web else { return }
            if case .failure = result { self.status = .failed }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard web === webView else { return }
        status = .failed
        loaded = false
    }

    private func discard() {
        timeout?.cancel()
        web?.navigationDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        sent = nil
        loaded = false
        owner = nil
    }

    func reset() {
        discard()
        status = .loading
    }
}
