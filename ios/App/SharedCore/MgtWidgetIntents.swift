import AppIntents
import Foundation

public struct MgtWidgetCommandIntent: AppIntent {
    public static var title: LocalizedStringResource = "MG Takip Komutu"
    public static var description = IntentDescription("MG aracınıza Widget veya Denetim Merkezi üzerinden komut gönderir.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "VIN")
    public var vin: String?

    @Parameter(title: "Komut")
    public var command: String

    @Parameter(title: "Yuva")
    public var slot: String?

    public init() {
        self.command = "lock"
    }

    public init(vin: String? = nil, command: String, slot: String? = nil) {
        self.vin = vin
        self.command = command
        self.slot = slot
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await MgtBackgroundCommandRunner.executeCommand(
            vin: vin,
            command: command,
            slot: slot
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}

public struct MgtStopChargeLiveActivityIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "Şarjı Durdur"
    public static var description = IntentDescription("Aktif şarj oturumunu durdurur.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "VIN")
    public var vin: String?

    public init() {}

    public init(vin: String? = nil) {
        self.vin = vin
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = await MgtBackgroundCommandRunner.executeCommand(
            vin: vin,
            command: "charge_stop",
            slot: "charge"
        )
        return .result(dialog: IntentDialog(stringLiteral: result.message))
    }
}
