import PhotosUI
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(MgtAppStore.self) private var store
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showLogoutConfirm = false
    @State private var showClearCacheConfirm = false

    var body: some View {
        List {
            // Hesap & Mod
            Section("Hesap") {
                infoRow("Mod", store.isDemo ? "Demo" : (store.profile.mode == "server" ? "Sunucu (mgtakip.online)" : "Telefon-yerel (iSmart)"))
                if let email = store.profile.email {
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

            // İzinler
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

            // Araç Görünümü & Birimler
            Section("Araç") {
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
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    store.setCustomVehicleImage(data)
                }
            }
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
