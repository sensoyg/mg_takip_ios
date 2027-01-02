import AppIntents
import Foundation

struct MgtSendDestinationIntent: AppIntent {
    static var title: LocalizedStringResource = "MG’ye Gönder"
    static var description = IntentDescription("Paylaşılan harita bağlantısını DiPlay’e iletmek üzere sunucuya gönderir.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Harita bağlantısı")
    var mapURL: URL

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let session = MgtSharedStore.shared.loadSession(), session.mode == "server",
              !session.demo, !session.vin.isEmpty else {
            return .result(dialog: "MG Takip’te sunucu hesabına giriş yapın ve aracınızı seçin.")
        }
        let client = MgtServerClient(serverUrl: session.effectiveServerUrl, token: session.accountToken)
        try await client.sendDestination(vin: session.vin, url: mapURL)
        return .result(dialog: "Hedef MG Takip sunucusuna ulaştı.")
    }
}

struct MgtBatteryStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Pil Durumu"
    static var description = IntentDescription("MG aracınızın güncel şarj ve menzil durumunu söyler.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let summary = MgtBackgroundCommandRunner.readStatusSummary()
        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}

struct MgtLockVehicleIntent: AppIntent {
    static var title: LocalizedStringResource = "Aracı Kilitle"
    static var description = IntentDescription("MG aracınızı kilitler.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await MgtBackgroundCommandRunner.executeCommand(command: "lock", slot: "lock")
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtUnlockVehicleIntent: AppIntent {
    static var title: LocalizedStringResource = "Kilidi Aç"
    static var description = IntentDescription("Onay aldıktan sonra MG aracınızın kilidini açar.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(
            result: .result(dialog: "Aracınızın kapı kilitleri açılsın mı?")
        )
        let result = await MgtBackgroundCommandRunner.executeCommand(command: "unlock", slot: "lock")
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtClimateIntent: AppIntent {
    static var title: LocalizedStringResource = "Klima Kontrolü"
    static var description = IntentDescription("MG aracınızın klimasını açar veya kapatır.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Aç", default: true)
    var turnOn: Bool

    @Parameter(title: "Sıcaklık (°C)", default: 22, inclusiveRange: (17, 33))
    var temperature: Int

    init() {
        self.turnOn = true
        self.temperature = 22
    }

    init(turnOn: Bool, temperature: Int = 22) {
        self.turnOn = turnOn
        self.temperature = temperature
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let cmd = turnOn ? "climate_on" : "climate_off"
        let result = await MgtBackgroundCommandRunner.executeCommand(
            command: cmd,
            temperatureC: temperature,
            slot: "climate"
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtDefrostIntent: AppIntent {
    static var title: LocalizedStringResource = "Ön Cam Çöz"
    static var description = IntentDescription("Ön cam buz çözme modunu başlatır.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await MgtBackgroundCommandRunner.executeCommand(command: "defrost", slot: "climate")
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtChargeIntent: AppIntent {
    static var title: LocalizedStringResource = "Şarj Kontrolü"
    static var description = IntentDescription("Aracınızın şarjını başlatır veya durdurur.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Başlat", default: true)
    var start: Bool

    init() {
        self.start = true
    }

    init(start: Bool) {
        self.start = start
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let cmd = start ? "charge_start" : "charge_stop"
        let result = await MgtBackgroundCommandRunner.executeCommand(command: cmd, slot: "charge")
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtFindCarIntent: AppIntent {
    static var title: LocalizedStringResource = "Aracı Bul"
    static var description = IntentDescription("Korna ve farları çalıştırarak aracınızı bulmanızı sağlar.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(
            result: .result(dialog: "Aracınızda korna ve farlar çalıştırılsın mı?")
        )
        let result = await MgtBackgroundCommandRunner.executeCommand(command: "find_car")
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtQuickActionIntent: AppIntent {
    static var title: LocalizedStringResource = "Hızlı Eylem"
    static var description = IntentDescription("MG Takip uygulamasını açıp kayıtlı hızlı eyleminizi çalıştırır.")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationCenter.default.post(name: Notification.Name("mgt.runQuickAction"), object: nil)
        }
        return .result()
    }
}

struct MgtHeatedSeatsIntent: AppIntent {
    static var title: LocalizedStringResource = "Koltuk Isıtma"
    static var description = IntentDescription("Ön sol ve sağ koltuk ısıtma seviyelerini ayarlar (0–3).")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Sol Koltuk (0-3)", default: 3, inclusiveRange: (0, 3))
    var leftLevel: Int

    @Parameter(title: "Sağ Koltuk (0-3)", default: 3, inclusiveRange: (0, 3))
    var rightLevel: Int

    init() {
        self.leftLevel = 3
        self.rightLevel = 3
    }

    init(leftLevel: Int, rightLevel: Int) {
        self.leftLevel = leftLevel
        self.rightLevel = rightLevel
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await MgtBackgroundCommandRunner.executeCommand(
            command: "heated_seats",
            seatLeft: min(3, max(0, leftLevel)),
            seatRight: min(3, max(0, rightLevel)),
            slot: "heated_seats"
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtSteeringWheelHeatIntent: AppIntent {
    static var title: LocalizedStringResource = "Direksiyon Isıtma"
    static var description = IntentDescription("Direksiyon ısıtmayı açar veya kapatır.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Aç", default: true)
    var turnOn: Bool

    init() {
        self.turnOn = true
    }

    init(turnOn: Bool) {
        self.turnOn = turnOn
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let onVal = turnOn ? 1 : 0
        let result = await MgtBackgroundCommandRunner.executeCommand(
            command: "steering_wheel_heat",
            seatLeft: onVal,
            steeringHeat: onVal,
            slot: "steering_wheel_heat"
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtTailgateIntent: AppIntent {
    static var title: LocalizedStringResource = "Bagajı Aç"
    static var description = IntentDescription("Onay aldıktan sonra MG aracınızın bagaj kilidini açar.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(
            result: .result(dialog: "Aracınızın bagaj kilidi açılsın mı?")
        )
        let result = await MgtBackgroundCommandRunner.executeCommand(command: "tailgate", slot: "tailgate")
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtTargetSocIntent: AppIntent {
    static var title: LocalizedStringResource = "Hedef Şarj Sınırı"
    static var description = IntentDescription("Hedef şarj yüzdesini 40–100 arasında 10'un katı olarak ayarlar.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Hedef (%)", default: 80, inclusiveRange: (40, 100))
    var targetSoc: Int

    init() {
        self.targetSoc = 80
    }

    init(targetSoc: Int) {
        self.targetSoc = targetSoc
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snapped = min(100, max(40, Int((Double(targetSoc) / 10.0).rounded()) * 10))
        let result = await MgtBackgroundCommandRunner.executeCommand(
            command: "target_soc",
            targetSoc: snapped,
            slot: "target_soc"
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtRefreshVehicleIntent: AppIntent {
    static var title: LocalizedStringResource = "Araç Durumunu Yenile"
    static var description = IntentDescription("Aracınızdan güncel batarya ve kilit verilerini çeker.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await MgtBackgroundCommandRunner.refreshTelemetry()
        return .result(dialog: IntentDialog(stringLiteral: result.summary))
    }
}

// Note: Apple strictly enforces at most 10 AppShortcut items in AppShortcutsProvider.
// MgtFindCarIntent, MgtTargetSocIntent, and MgtRefreshVehicleIntent remain available in Shortcuts app.
struct MgtAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: MgtBatteryStatusIntent(),
            phrases: [
                "\(.applicationName) şarj durumu",
                "\(.applicationName) pil yüzdesi",
                "\(.applicationName) menzil kaç"
            ],
            shortTitle: "Pil Durumu",
            systemImageName: "battery.75"
        )
        AppShortcut(
            intent: MgtLockVehicleIntent(),
            phrases: [
                "\(.applicationName) aracı kilitle",
                "\(.applicationName) kilitle"
            ],
            shortTitle: "Kilitle",
            systemImageName: "lock.fill"
        )
        AppShortcut(
            intent: MgtUnlockVehicleIntent(),
            phrases: [
                "\(.applicationName) kilidi aç",
                "\(.applicationName) aracı aç"
            ],
            shortTitle: "Kilidi Aç",
            systemImageName: "lock.open.fill"
        )
        AppShortcut(
            intent: MgtClimateIntent(),
            phrases: [
                "\(.applicationName) klimayı aç",
                "\(.applicationName) aracı ısıt"
            ],
            shortTitle: "Klima Aç",
            systemImageName: "fan.fill"
        )
        AppShortcut(
            intent: MgtDefrostIntent(),
            phrases: [
                "\(.applicationName) ön cam çöz",
                "\(.applicationName) buz çöz"
            ],
            shortTitle: "Ön Cam Çöz",
            systemImageName: "windshield.front.and.heat.waves"
        )
        AppShortcut(
            intent: MgtHeatedSeatsIntent(),
            phrases: [
                "\(.applicationName) koltuk ısıtmayı aç",
                "\(.applicationName) koltukları ısıt"
            ],
            shortTitle: "Koltuk Isıtma",
            systemImageName: "heat.waves"
        )
        AppShortcut(
            intent: MgtSteeringWheelHeatIntent(),
            phrases: [
                "\(.applicationName) direksiyon ısıtmayı aç"
            ],
            shortTitle: "Direksiyon Isıt",
            systemImageName: "steeringwheel"
        )
        AppShortcut(
            intent: MgtChargeIntent(),
            phrases: [
                "\(.applicationName) şarjı başlat"
            ],
            shortTitle: "Şarj Başlat",
            systemImageName: "bolt.fill"
        )
        AppShortcut(
            intent: MgtTailgateIntent(),
            phrases: [
                "\(.applicationName) bagajı aç"
            ],
            shortTitle: "Bagajı Aç",
            systemImageName: "car.side.rear.open"
        )
        AppShortcut(
            intent: MgtQuickActionIntent(),
            phrases: [
                "\(.applicationName) hızlı eylem"
            ],
            shortTitle: "Hızlı Eylem",
            systemImageName: "sparkles"
        )
    }
}
