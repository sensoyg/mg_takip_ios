import SwiftUI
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
    @State private var ready = false
    @State private var battery = false
    let page: VehiclePage
    let sample: MgtSample?
    var climateControls: AnyView? = nil
    @ViewBuilder var fallback: () -> Fallback

    private var state: SceneState {
        let charging = sample?.isCharging == true
        let ac = [1,2,3].contains(sample?.chargeCode ?? -1)
        let kind = sample?.isDcCharge == true ? "dc" : ac ? "ac" : ""
        let target = sample?.hvacSetpointC ?? Double(store.targetClimateTemp)
        return SceneState(page: (battery && sample?.soc != nil ? VehiclePage.battery : page).rawValue,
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
                    if !ready { fallback() }
                    if visible {
                        VehicleCanvas(state: state, ready: $ready)
                            .id(hd)
                            .opacity(ready ? 1 : 0.01)
                            .allowsHitTesting(ready && page != .climate)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: page == .control ? 370 : page == .climate ? 300 : 205)
                .overlay(alignment: .topTrailing) {
                    if ready && page == .charge && sample?.soc != nil {
                        Button {
                            battery.toggle()
                        } label: {
                            Image(systemName: battery ? "car.fill" : "battery.100")
                                .frame(width: 44, height: 44).background(.thinMaterial, in: Circle())
                        }.buttonStyle(.plain)
                        .accessibilityLabel(battery ? "Araca dön" : "Batarya doluluğunu göster")
                    }
                }
                .padding(.bottom, ready && climateControls != nil ? 60 : 0)
                .overlay(alignment: .bottom) { if ready { climateControls } }
                .onChange(of: hd) { _, _ in ready = false }
                .onAppear { visible = true }
                .onDisappear { visible = false; ready = false }
            } else { fallback() }
        }
    }
}

private struct VehicleCanvas: UIViewRepresentable {
    let state: SceneState
    @Binding var ready: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        for name in ["vehicleReady", "vehicleError"] {
            config.userContentController.add(context.coordinator, name: name)
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        view.scrollView.pinchGestureRecognizer?.isEnabled = false
        view.isOpaque = false
        view.backgroundColor = .clear
        if let file = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "public/vehicle") {
            view.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync(view)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.navigationDelegate = nil
        view.stopLoading()
        view.evaluateJavaScript("window.mgPause?.()", completionHandler: nil)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        static var lastPage = ""
        var parent: VehicleCanvas
        var loaded = false
        var sent: SceneState?
        init(_ parent: VehicleCanvas) { self.parent = parent }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let data = try? ModelFile.checked(ModelFile.url) else { return }
            webView.callAsyncJavaScript("window.mgLoad(encoded)", arguments: ["encoded": data.base64EncodedString()],
                                        in: nil, in: .page) { [weak self, weak webView] result in
                guard case .success = result, let self, let webView else { return }
                self.loaded = true
                self.sync(webView)
            }
        }

        func sync(_ view: WKWebView) {
            let state = parent.state
            guard loaded, sent != state, let data = try? JSONEncoder().encode(state),
                  let value = try? JSONSerialization.jsonObject(with: data) else { return }
            sent = state
            view.callAsyncJavaScript("window.mgSet(value, previous)", arguments: ["value": value, "previous": Self.lastPage],
                                     in: nil, in: .page, completionHandler: nil)
            if state.active { Self.lastPage = state.page }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            parent.ready = message.name == "vehicleReady"
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.ready = false
            loaded = false
        }
    }
}
