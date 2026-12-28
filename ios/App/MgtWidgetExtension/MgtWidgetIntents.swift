import AppIntents
import Foundation

struct MgtWidgetCommandIntent: AppIntent {
    static var title: LocalizedStringResource = "MG Takip Komutu"
    static var description = IntentDescription("MG aracınıza Widget veya Denetim Merkezi üzerinden komut gönderir.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "VIN")
    var vin: String?

    @Parameter(title: "Komut")
    var command: String

    @Parameter(title: "Yuva")
    var slot: String?

    init() {
        self.command = "lock"
    }

    init(vin: String? = nil, command: String, slot: String? = nil) {
        self.vin = vin
        self.command = command
        self.slot = slot
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await MgtBackgroundCommandRunner.executeCommand(
            vin: vin,
            command: command,
            slot: slot
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

struct MgtStopChargeLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Şarjı Durdur"
    static var description = IntentDescription("Aktif şarj oturumunu durdurur.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "VIN")
    var vin: String?

    init() {}

    init(vin: String? = nil) {
        self.vin = vin
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await MgtBackgroundCommandRunner.executeCommand(
            vin: vin,
            command: "charge_stop",
            slot: "charge"
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}
