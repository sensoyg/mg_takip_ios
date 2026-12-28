import AppIntents
import Foundation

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
        if let url = URL(string: "mgtakip://voice?command=hizli+eylem") {
            await MainActor.run {
                MgtBridgeRouter.shared.handle(url: url)
            }
        }
        return .result()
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
            intent: MgtChargeIntent(),
            phrases: [
                "\(.applicationName) şarjı başlat"
            ],
            shortTitle: "Şarj Başlat",
            systemImageName: "bolt.fill"
        )
        AppShortcut(
            intent: MgtFindCarIntent(),
            phrases: [
                "\(.applicationName) korna çal",
                "\(.applicationName) aracı bul"
            ],
            shortTitle: "Aracı Bul",
            systemImageName: "horn.fill"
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
