import SwiftUI

struct MgtRootView: View {
    @Environment(MgtAppStore.self) private var store

    @StateObject private var vehicleRenderer = VehicleRenderer()
    @AppStorage("vehicle3D") private var vehicleEnabled = false

    var body: some View {
        @Bindable var bindableStore = store

        ZStack(alignment: .top) {
            CarTheme.background.ignoresSafeArea()

            if store.isBooting {
                bootView
            } else if !store.isSignedIn {
                AuthEntryView()
                    .transition(.opacity)
            } else {
                NavigationStack(path: $bindableStore.navigationPath) {
                    HomeView()
                        .navigationDestination(for: MgtRoute.self) { route in
                            switch route {
                            case .control:
                                ControlView()
                            case .climate:
                                ClimateView()
                            case .charge:
                                ChargingView()
                            case .location:
                                LocationView()
                            case .tripsHistory, .drive:
                                TripsHistoryView()
                            case .batteryReports:
                                BatteryReportsView(initialTab: .overview)
                            case .charts:
                                BatteryReportsView(initialTab: .telemetry)
                            case .schedule:
                                ScheduleView()
                            case .settings:
                                SettingsView()
                            }
                        }
                }
                .environmentObject(vehicleRenderer)
                .tint(CarTheme.textPrimary)
                .transition(.opacity)
            }

            if let status = store.commandStatus {
                MgtCommandStatusBanner(status: status) {
                    store.dismissCommandStatus()
                }
                .padding(.top, 8)
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(55)
            } else if let toast = store.toast {
                MgtToastBanner(toast: toast)
                    .padding(.top, 8)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
            }
        }
        .onChange(of: vehicleEnabled) { _, enabled in
            if !enabled { vehicleRenderer.reset() }
        }
        .onChange(of: store.isSignedIn) { _, signedIn in
            if !signedIn { vehicleRenderer.reset() }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $bindableStore.activeSheet) { sheet in
            switch sheet {
            case .vehicleInfo:
                VehicleInfoSheet()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(CarTheme.background)
            case .setup:
                AuthEntryView(isModal: true)
                    .presentationDragIndicator(.visible)
                    .presentationBackground(CarTheme.background)
            case .privacy:
                PrivacySheetView()
                    .presentationDragIndicator(.visible)
                    .presentationBackground(CarTheme.background)
            case .legacyWeb:
                LegacyWebSheetView()
                    .presentationDragIndicator(.visible)
                    .presentationBackground(CarTheme.background)
            }
        }
    }

    private var bootView: some View {
        VStack(spacing: 16) {
            Spacer()
            ZStack {
                Circle()
                    .strokeBorder(CarTheme.hairlineStrong, lineWidth: 1.5)
                    .frame(width: 68, height: 68)
                Text("MG")
                    .font(.system(size: 20, weight: .semibold))
                    .tracking(2.4)
                    .foregroundStyle(CarTheme.textPrimary)
            }
            ProgressView()
                .tint(CarTheme.textSecondary)
                .controlSize(.small)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CarTheme.background)
    }
}

private struct MgtToastBanner: View {
    let toast: MgtToast

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(toast.isError ? CarTheme.warning : CarTheme.textPrimary)
            Text(toast.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CarTheme.textPrimary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .carSurface(
            cornerRadius: 22,
            strokeColor: toast.isError ? CarTheme.warning.opacity(0.4) : CarTheme.hairlineStrong
        )
    }
}

private struct MgtCommandStatusBanner: View {
    let status: MgtCommandStatus
    let onDismiss: () -> Void

    private var accentColor: Color {
        switch status.state {
        case .sending, .verifying: return CarTheme.textPrimary
        case .done: return CarTheme.charging
        case .failed, .unconfirmed: return CarTheme.warning
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if status.state == .sending || status.state == .verifying {
                    ProgressView()
                        .controlSize(.small)
                        .tint(accentColor)
                } else if status.state == .done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accentColor)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accentColor)
                }
            }
            Text(status.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CarTheme.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(CarTheme.textSecondary)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Kapat")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        .carSurface(
            cornerRadius: 22,
            strokeColor: status.state == .failed || status.state == .unconfirmed
                ? CarTheme.warning.opacity(0.45)
                : (status.state == .done ? CarTheme.charging.opacity(0.35) : CarTheme.hairlineStrong)
        )
    }
}

struct LegacyWebSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CapacitorView()
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Yedek Web Arayüzü")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Kapat") { dismiss() }
                            .foregroundStyle(CarTheme.textPrimary)
                    }
                }
        }
        .preferredColorScheme(.dark)
    }
}

struct PrivacySheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section(
                        title: "Veri Depolama",
                        body: "Telefon-yerel modda iSmart şifreniz ve oturum anahtarlarınız cihazınızdaki iOS Keychain içinde, araç geçmişiniz ise yalnızca bu telefonda saklanır."
                    )
                    section(
                        title: "Konum Gizliliği",
                        body: "Geçmiş sürüş konum kaydı kapalı olsa bile yalnızca en son araç konumu Harita ekranında göstermek amacıyla yerelde tutulur. Telefon konumunuz yalnızca mesafeyi ölçtüğünüzde veya haritayı açtığınızda istenir."
                    )
                    section(
                        title: "Üçüncü Taraf & Reklam",
                        body: "Uygulamada reklam, analitik veya izleme SDK'sı bulunmaz. Uzaktan komutlar doğrudan kendi iSmart hesabınızla (veya tercih ettiyseniz mgtakip.online sunucusuyla) iletişim kurar."
                    )
                    section(
                        title: "Bağımsız Proje",
                        body: "MG Takip, MG veya SAIC ile bağlantılı değildir; yalnızca kullanıcının kendi hesabına ait araç verilerini gösterir."
                    )
                }
                .padding(20)
            }
            .background(CarTheme.background)
            .navigationTitle("Gizlilik")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Bitti") { dismiss() }
                        .foregroundStyle(CarTheme.textPrimary)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func section(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CarTheme.textPrimary)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(CarTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .carSurface(cornerRadius: 14)
    }
}
