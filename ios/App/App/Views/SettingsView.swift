import PhotosUI
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(MgtAppStore.self) private var store

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showLogoutConfirm = false
    @State private var showClearCacheConfirm = false

    // Vehicle name editing
    @State private var vehicleNameDraft = ""

    // Minimum trip distance (works in self-hosted & local mode)
    @State private var minTripKmDraft = "0,3"
    private let minTripPresets: [Double] = [0.0, 0.2, 0.3, 0.5, 1.0, 2.0]

    // Self-hosted tariff settings
    @State private var acPriceDraft = ""
    @State private var dcPriceDraft = ""
    @State private var isSavingTariffs = false
    @State private var isRunningBackup = false

    // Device keys
    @State private var showNewKeySheet = false
    @State private var createdKeyToCopy: MgtServerCreatedDeviceKey?

    // Saved places
    @State private var showAddPlaceSheet = false

    var body: some View {
        List {
            // Hesap & Mod
            Section("Hesap") {
                infoRow("Mod", modeLabel)
                if store.isServerMode {
                    infoRow("Sunucu", store.currentServerUrl)
                }
                if let email = store.profile.email, !email.isEmpty {
                    infoRow("E-posta", email)
                } else if let ismart = store.profile.ismart {
                    infoRow("iSmart", ismart.username)
                }
                Button("Bağlantıyı Değiştir / Hesap Ekle") {
                    store.activeSheet = .setup
                }
                .foregroundStyle(CarTheme.textPrimary)
            }
            .listRowBackground(CarTheme.surface)

            // Araç Görünümü & İsim
            Section("Araç") {
                if let vin = store.currentVehicle?.vin {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Görünen Araç Adı")
                            .font(.caption)
                            .foregroundStyle(CarTheme.textSecondary)
                        HStack(spacing: 10) {
                            TextField("Örn. Siyah MG4", text: $vehicleNameDraft)
                                .foregroundStyle(CarTheme.textPrimary)
                                .textInputAutocapitalization(.words)
                            Button("Kaydet") {
                                store.setVehicleDisplayName(vehicleNameDraft, for: vin)
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CarTheme.textPrimary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Picker(
                    "Lastik basınç birimi",
                    selection: Binding(
                        get: { store.settings.pressureUnit },
                        set: { unit in store.updateSettings { $0.pressureUnit = unit } }
                    )
                ) {
                    Text("bar").tag("bar")
                    Text("psi").tag("psi")
                    Text("kPa").tag("kPa")
                }

                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label("Özel araç fotoğrafı seç", systemImage: "photo")
                        .foregroundStyle(CarTheme.textPrimary)
                }
                if store.currentCustomImage != nil {
                    Button("Varsayılan MG4 görseline dön", role: .destructive) {
                        store.setCustomVehicleImage(nil)
                    }
                }
            }
            .listRowBackground(CarTheme.surface)

            // Minimum Yolculuk Mesafesi (both self-hosted and local mode)
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Minimum Yolculuk Mesafesi")
                            .foregroundStyle(CarTheme.textPrimary)
                        Spacer()
                        Text("\(CarFormatters.decimal(store.settings.minTripDistanceKm, digits: 1)) km")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.charging)
                    }

                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(minTripPresets, id: \.self) { preset in
                                let active = abs(store.settings.minTripDistanceKm - preset) < 0.01
                                Button {
                                    CarHaptics.selection()
                                    minTripKmDraft = CarFormatters.decimal(preset, digits: 1)
                                    Task { await store.updateMinTripDistance(preset) }
                                } label: {
                                    Text(preset == 0 ? "Tümü" : "\(CarFormatters.decimal(preset, digits: 1)) km")
                                        .font(.caption.weight(.medium))
                                        .monospacedDigit()
                                        .foregroundStyle(active ? .black : CarTheme.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            active ? CarTheme.textPrimary : CarTheme.surfacePressed,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)

                    HStack(spacing: 10) {
                        TextField("0,3", text: $minTripKmDraft)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                            .foregroundStyle(CarTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text("km")
                            .font(.footnote)
                            .foregroundStyle(CarTheme.textSecondary)
                        Button("Uygula") {
                            if let parsed = HistoryFormatters.parseDecimal(minTripKmDraft) {
                                let clamped = MgtPollSettings.clampMinTripDistance(parsed)
                                minTripKmDraft = CarFormatters.decimal(clamped, digits: 1)
                                Task { await store.updateMinTripDistance(clamped) }
                            } else {
                                store.showToast("Geçerli bir mesafe (0–50 km) girin.", isError: true)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CarTheme.textPrimary)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Yolculuk Kaydı")
            } footer: {
                Text("Bu mesafenin altındaki kısa hareketler yolculuk listesinde ve rapor toplamlarında gizlenir (0–50 km).")
            }
            .listRowBackground(CarTheme.surface)

            // Öz-Sunucu Yönetimi (Self-Hosted Only)
            if store.isServerMode {
                Section("Öz-Sunucu Yönetimi") {
                    Button {
                        Task {
                            await store.refreshServerData()
                            await store.refreshDeviceKeys()
                            await store.refreshBackups()
                            syncDraftsFromStore()
                            store.showToast("Sunucu verileri yenilendi.")
                        }
                    } label: {
                        HStack {
                            Label("Sunucu Verilerini Yenile", systemImage: "arrow.clockwise")
                                .foregroundStyle(CarTheme.textPrimary)
                            Spacer()
                            if store.isLoadingServerData {
                                ProgressView().controlSize(.small).tint(CarTheme.textSecondary)
                            }
                        }
                    }

                    // Tariffs
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Elektrik Tarifeleri (₺/kWh)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(CarTheme.textSecondary)
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("AC").font(.caption2).foregroundStyle(CarTheme.textTertiary)
                                TextField("2,60", text: $acPriceDraft)
                                    .keyboardType(.decimalPad)
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.textPrimary)
                                    .padding(10)
                                    .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("DC").font(.caption2).foregroundStyle(CarTheme.textTertiary)
                                TextField("10,50", text: $dcPriceDraft)
                                    .keyboardType(.decimalPad)
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.textPrimary)
                                    .padding(10)
                                    .background(CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                        HStack {
                            if let avg = store.serverWeightedEnergyPriceTry {
                                Text("Ağırlıklı ort.: ₺\(CarFormatters.decimal(avg, digits: 2))/kWh")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.textSecondary)
                            }
                            Spacer()
                            Button {
                                Task { await saveTariffs() }
                            } label: {
                                if isSavingTariffs {
                                    ProgressView().controlSize(.small).tint(CarTheme.textPrimary)
                                } else {
                                    Text("Tarifeleri Kaydet")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(CarTheme.textPrimary)
                                }
                            }
                            .disabled(isSavingTariffs)
                        }
                    }
                    .padding(.vertical, 4)

                    // Device keys
                    NavigationLink {
                        ServerDeviceKeysView(
                            showNewKeySheet: $showNewKeySheet,
                            createdKeyToCopy: $createdKeyToCopy
                        )
                    } label: {
                        HStack {
                            Label("MG4Control Cihaz Anahtarları", systemImage: "key.fill")
                                .foregroundStyle(CarTheme.textPrimary)
                            Spacer()
                            Text("\(store.serverDeviceKeys.filter { !$0.revoked }.count)")
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textSecondary)
                        }
                    }

                    // SQLite Backups
                    Button {
                        Task {
                            isRunningBackup = true
                            defer { isRunningBackup = false }
                            do {
                                _ = try await store.runBackup()
                            } catch {
                                store.showToast(error.localizedDescription, isError: true)
                            }
                        }
                    } label: {
                        HStack {
                            Label("Şimdi SQLite Yedek Al", systemImage: "externaldrive.badge.plus")
                                .foregroundStyle(CarTheme.textPrimary)
                            Spacer()
                            if isRunningBackup {
                                ProgressView().controlSize(.small).tint(CarTheme.textSecondary)
                            }
                        }
                    }
                    .disabled(isRunningBackup)

                    ForEach(store.serverBackups.prefix(5)) { bk in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bk.filename)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(CarTheme.textPrimary)
                                    .lineLimit(1)
                                Text(CarFormatters.dayMonthTime.string(from: Date(timeIntervalSince1970: bk.createdAt / 1000.0)))
                                    .font(.caption2)
                                    .foregroundStyle(CarTheme.textTertiary)
                            }
                            Spacer()
                            Text(formatBytes(bk.size))
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(CarTheme.textSecondary)
                        }
                    }
                }
                .listRowBackground(CarTheme.surface)
            }

            // Kayıtlı Yerler (Saved Places)
            Section {
                if store.savedPlaces.isEmpty {
                    Text("Henüz kayıtlı yer yok. \"Ev\", \"İş\", \"YTÜ\" gibi yerleri ekleyerek zaman çizelgesinde isimlerini görebilirsiniz.")
                        .font(.footnote)
                        .foregroundStyle(CarTheme.textSecondary)
                } else {
                    ForEach(store.savedPlaces) { place in
                        HStack(spacing: 12) {
                            Image(systemName: place.icon)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(CarTheme.textSecondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(CarTheme.textPrimary)
                                Text("\(Int(place.radiusM.rounded())) m yarıçap")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(CarTheme.textTertiary)
                            }
                            Spacer()
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Sil", role: .destructive) {
                                store.deleteSavedPlace(id: place.id)
                            }
                        }
                    }
                }
                Button {
                    showAddPlaceSheet = true
                } label: {
                    Label("Yeni Yer Ekle", systemImage: "plus.circle")
                        .foregroundStyle(CarTheme.textPrimary)
                }
            } header: {
                Text("Kayıtlı Yerler")
            }
            .listRowBackground(CarTheme.surface)

            // Komut İzinleri
            Section("Komut İzinleri") {
                Toggle(
                    "Yazma komutlarına izin ver",
                    isOn: Binding(
                        get: { store.settings.allowWrite },
                        set: { val in store.updateSettings { $0.allowWrite = val } }
                    )
                )
                .tint(CarTheme.charging)

                Toggle(
                    "Hassas komutlar (Kilit aç, Bagaj, Korna)",
                    isOn: Binding(
                        get: { store.settings.allowSensitive },
                        set: { val in store.updateSettings { $0.allowSensitive = val } }
                    )
                )
                .tint(CarTheme.charging)
            }
            .listRowBackground(CarTheme.surface)

            // Bildirimler
            Section("Bildirimler") {
                infoRow("Sistem İzni", store.notificationsGranted ? "Açık" : "Kapalı")
                infoRow("Canlı Etkinlik", store.liveActivitiesEnabled ? "Hazır" : "Kapalı")
                if !store.notificationsGranted {
                    Button("Bildirim İzni İste") {
                        Task { await store.requestNotificationsPermission() }
                    }
                    .foregroundStyle(CarTheme.textPrimary)
                }

                Toggle(
                    "Şarj tamamlandı",
                    isOn: Binding(
                        get: { store.notificationPrefs.chargeComplete },
                        set: { v in
                            var p = store.notificationPrefs
                            p.chargeComplete = v
                            store.saveNotificationPrefs(p)
                        }
                    )
                )
                .tint(CarTheme.charging)

                Toggle(
                    "Düşük batarya (<%20)",
                    isOn: Binding(
                        get: { store.notificationPrefs.lowBattery },
                        set: { v in
                            var p = store.notificationPrefs
                            p.lowBattery = v
                            store.saveNotificationPrefs(p)
                        }
                    )
                )
                .tint(CarTheme.charging)

                Toggle(
                    "Komut başarısız",
                    isOn: Binding(
                        get: { store.notificationPrefs.commandFailed },
                        set: { v in
                            var p = store.notificationPrefs
                            p.commandFailed = v
                            store.saveNotificationPrefs(p)
                        }
                    )
                )
                .tint(CarTheme.charging)

                Button("iOS Uygulama Ayarlarını Aç") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .foregroundStyle(CarTheme.textSecondary)
            }
            .listRowBackground(CarTheme.surface)

            // Veri & Gizlilik
            Section("Veri ve Gizlilik") {
                Toggle(
                    "Geçmiş konum kaydını tut",
                    isOn: Binding(
                        get: { store.settings.saveLocations },
                        set: { val in store.updateSettings { $0.saveLocations = val } }
                    )
                )
                .tint(CarTheme.charging)

                Toggle(
                    "Veri toplamayı duraklat",
                    isOn: Binding(
                        get: { store.settings.dataPaused },
                        set: { val in store.updateSettings { $0.dataPaused = val } }
                    )
                )
                .tint(CarTheme.warning)

                infoRow("Toplam ölçüm", "\(store.currentSamples.count)")

                Button("Eski ölçümleri temizle") {
                    store.pruneOldSamples()
                }
                .foregroundStyle(CarTheme.textPrimary)

                Button("Yerel önbelleği temizle", role: .destructive) {
                    showClearCacheConfirm = true
                }

                Button("Gizlilik Politikası") {
                    store.activeSheet = .privacy
                }
                .foregroundStyle(CarTheme.textPrimary)
            }
            .listRowBackground(CarTheme.surface)

            // Gelişmiş / Yedek
            Section("Gelişmiş") {
                Button("Eski web arayüzünü aç (Yedek)") {
                    store.activeSheet = .legacyWeb
                }
                .foregroundStyle(CarTheme.textSecondary)
            }
            .listRowBackground(CarTheme.surface)

            Section {
                Button("Çıkış Yap", role: .destructive) {
                    showLogoutConfirm = true
                }
            }
            .listRowBackground(CarTheme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(CarTheme.background)
        .navigationTitle("Ayarlar")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            syncDraftsFromStore()
            if store.isServerMode {
                await store.refreshServerData()
                await store.refreshDeviceKeys()
                await store.refreshBackups()
                syncDraftsFromStore()
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    store.setCustomVehicleImage(data)
                }
            }
        }
        .sheet(isPresented: $showAddPlaceSheet) {
            AddSavedPlaceSheet()
                .presentationDragIndicator(.visible)
                .presentationBackground(CarTheme.background)
        }
        .sheet(isPresented: $showNewKeySheet) {
            CreateDeviceKeySheet { created in
                createdKeyToCopy = created
            }
            .presentationDragIndicator(.visible)
            .presentationBackground(CarTheme.background)
        }
        .sheet(item: $createdKeyToCopy) { created in
            OneTimeDeviceKeySheet(created: created)
                .presentationDragIndicator(.visible)
                .presentationBackground(CarTheme.background)
        }
        .confirmationDialog("Yerel ölçüm önbelleği silinecek.", isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
            Button("Temizle", role: .destructive) { store.clearLocalCache() }
            Button("Vazgeç", role: .cancel) {}
        }
        .confirmationDialog("Hesaptan çıkış yapılacak ve yerel veriler silinecek.", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("Çıkış Yap", role: .destructive) { store.logout() }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    private var modeLabel: String {
        if store.isDemo { return "Demo" }
        return store.isServerMode ? "Öz-Sunucu" : "Telefon-yerel (iSmart)"
    }

    private func syncDraftsFromStore() {
        if let vin = store.currentVehicle?.vin {
            vehicleNameDraft = store.customDisplayName(for: vin)
        }
        minTripKmDraft = CarFormatters.decimal(store.settings.minTripDistanceKm, digits: 1)
        if let srv = store.serverSettings {
            acPriceDraft = CarFormatters.decimal(srv.acPriceTry, digits: 2)
            dcPriceDraft = CarFormatters.decimal(srv.dcPriceTry, digits: 2)
        }
    }

    private func saveTariffs() async {
        guard let ac = HistoryFormatters.parseDecimal(acPriceDraft), ac >= 0,
              let dc = HistoryFormatters.parseDecimal(dcPriceDraft), dc >= 0 else {
            store.showToast("Geçerli AC/DC birim fiyatı girin.", isError: true)
            return
        }
        isSavingTariffs = true
        defer { isSavingTariffs = false }
        do {
            _ = try await store.updateServerSettings(
                MgtServerSettingsPatch(acPriceTry: ac, dcPriceTry: dc)
            )
            syncDraftsFromStore()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        if bytes >= 1_048_576 {
            return "\(CarFormatters.decimal(Double(bytes) / 1_048_576.0, digits: 1)) MB"
        }
        return "\(max(1, bytes / 1024)) KB"
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(CarTheme.textSecondary)
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(CarTheme.textPrimary)
                .lineLimit(1)
        }
    }
}

// MARK: - Device Keys Sub-View & Sheets

private struct ServerDeviceKeysView: View {
    @Environment(MgtAppStore.self) private var store
    @Binding var showNewKeySheet: Bool
    @Binding var createdKeyToCopy: MgtServerCreatedDeviceKey?

    var body: some View {
        List {
            Section {
                Button {
                    showNewKeySheet = true
                } label: {
                    Label("Yeni Yazma Anahtarı Oluştur", systemImage: "plus.circle.fill")
                        .fontWeight(.semibold)
                        .foregroundStyle(CarTheme.charging)
                }
            } footer: {
                Text("Bu anahtar yalnızca /api/ingest/mg4control/* uç noktalarına yazabilir; araç komutu gönderemez veya panel verisi okuyamaz.")
            }
            .listRowBackground(CarTheme.surface)

            Section("Mevcut Anahtarlar") {
                if store.serverDeviceKeys.isEmpty {
                    Text("Henüz cihaz anahtarı oluşturulmadı.")
                        .font(.footnote)
                        .foregroundStyle(CarTheme.textSecondary)
                } else {
                    ForEach(store.serverDeviceKeys) { key in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(key.label)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(CarTheme.textPrimary)
                                Text("\(key.keyPrefix)… · \(key.vin ?? "Tümü")")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(CarTheme.textSecondary)
                            }
                            Spacer()
                            if key.revoked {
                                Text("İptal")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(CarTheme.warning)
                            } else {
                                Button("İptal Et", role: .destructive) {
                                    Task {
                                        do {
                                            try await store.revokeDeviceKey(id: key.id)
                                        } catch {
                                            store.showToast(error.localizedDescription, isError: true)
                                        }
                                    }
                                }
                                .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }
            }
            .listRowBackground(CarTheme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(CarTheme.background)
        .navigationTitle("Cihaz Anahtarları")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.refreshDeviceKeys()
        }
    }
}

private struct CreateDeviceKeySheet: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onCreated: (MgtServerCreatedDeviceKey) -> Void

    @State private var label = "MG4 Ekran"
    @State private var vin = ""
    @State private var isCreating = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Anahtar Bilgisi") {
                    TextField("Etiket (ör. MG4 Ekran)", text: $label)
                    TextField("VIN kısıtı (opsiyonel)", text: $vin)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                .listRowBackground(CarTheme.surface)

                Section {
                    Button {
                        Task {
                            isCreating = true
                            defer { isCreating = false }
                            do {
                                let created = try await store.createDeviceKey(
                                    label: label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "MG4 Ekran" : label,
                                    vin: vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                                )
                                dismiss()
                                onCreated(created)
                            } catch {
                                store.showToast(error.localizedDescription, isError: true)
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if isCreating {
                                ProgressView().tint(CarTheme.textPrimary)
                            } else {
                                Text("Anahtar Oluştur").fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isCreating)
                }
                .listRowBackground(CarTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(CarTheme.background)
            .navigationTitle("Yeni Cihaz Anahtarı")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Vazgeç") { dismiss() }
                }
            }
            .onAppear {
                if let activeVin = store.currentVehicle?.vin, !activeVin.isEmpty {
                    vin = activeVin
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct OneTimeDeviceKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    let created: MgtServerCreatedDeviceKey
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "key.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(CarTheme.charging)
                    .padding(.top, 20)

                Text("Bu anahtar yalnızca bir kez gösterilir. Şimdi kopyalayıp MG4Control yapılandırmasına ekleyin.")
                    .font(.subheadline)
                    .foregroundStyle(CarTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)

                Text(created.key)
                    .font(.footnote.monospaced())
                    .foregroundStyle(CarTheme.textPrimary)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .carSurface(cornerRadius: 12)
                    .padding(.horizontal, 20)

                Button {
                    UIPasteboard.general.string = created.key
                    CarHaptics.success()
                    copied = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "Kopyalandı" : "Anahtarı Kopyala")
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(CarTheme.textPrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)

                Spacer()
            }
            .background(CarTheme.background)
            .navigationTitle(created.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kapat") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Add Saved Place Sheet

private struct AddSavedPlaceSheet: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var icon = "house.fill"
    @State private var latDraft = ""
    @State private var lonDraft = ""
    @State private var radiusM: Double = 150

    private let iconOptions = ["house.fill", "briefcase.fill", "graduationcap.fill", "bolt.car.fill", "mappin.circle.fill"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Yer Bilgisi") {
                    TextField("Ad (ör. Ev, YTÜ, İş)", text: $name)
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(iconOptions, id: \.self) { symbol in
                                Button {
                                    icon = symbol
                                } label: {
                                    Image(systemName: symbol)
                                        .font(.system(size: 18))
                                        .foregroundStyle(icon == symbol ? .black : CarTheme.textPrimary)
                                        .frame(width: 44, height: 44)
                                        .background(
                                            icon == symbol ? CarTheme.textPrimary : CarTheme.surfacePressed,
                                            in: Circle()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)
                }
                .listRowBackground(CarTheme.surface)

                Section("Konum") {
                    TextField("Enlem (lat)", text: $latDraft)
                        .keyboardType(.numbersAndPunctuation)
                        .monospacedDigit()
                    TextField("Boylam (lon)", text: $lonDraft)
                        .keyboardType(.numbersAndPunctuation)
                        .monospacedDigit()
                    Button {
                        if let loc = store.currentLocation {
                            latDraft = String(format: "%.6f", loc.lat)
                            lonDraft = String(format: "%.6f", loc.lon)
                            CarHaptics.selection()
                        } else {
                            store.showToast("Aracın güncel konumu bulunamadı.", isError: true)
                        }
                    } label: {
                        Label("Aracın Mevcut Konumunu Kullan", systemImage: "location.fill")
                            .foregroundStyle(CarTheme.charging)
                    }
                }
                .listRowBackground(CarTheme.surface)

                Section("Yarıçap: \(Int(radiusM.rounded())) m") {
                    Slider(value: $radiusM, in: 50...500, step: 25)
                        .tint(CarTheme.textPrimary)
                }
                .listRowBackground(CarTheme.surface)

                Section {
                    Button {
                        guard let lat = HistoryFormatters.parseDecimal(latDraft),
                              let lon = HistoryFormatters.parseDecimal(lonDraft) else {
                            store.showToast("Geçerli enlem ve boylam girin.", isError: true)
                            return
                        }
                        store.addSavedPlace(
                            MgtSavedPlace(name: name, lat: lat, lon: lon, radiusM: radiusM, icon: icon)
                        )
                        dismiss()
                    } label: {
                        HStack {
                            Spacer()
                            Text("Yeri Kaydet").fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .listRowBackground(CarTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(CarTheme.background)
            .navigationTitle("Yeni Kayıtlı Yer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Vazgeç") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
