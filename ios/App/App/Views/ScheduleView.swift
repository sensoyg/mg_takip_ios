import SwiftUI

struct ScheduleView: View {
    @Environment(MgtAppStore.self) private var store

    @State private var editingRule: MgtAutomation?
    @State private var showNewRuleSheet = false
    @State private var showQuickEditor = false

    private let dayNames = ["Paz", "Pzt", "Sal", "Çar", "Per", "Cum", "Cmt"]

    var body: some View {
        List {
            Section("Hızlı Başlat") {
                if let quick = store.quickAction {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(quick.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(CarTheme.textPrimary)
                            Text(quick.actions.map(\.label).joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(CarTheme.textSecondary)
                        }
                        Spacer()
                        Button("Çalıştır") {
                            Task { await store.runQuickAction() }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(CarTheme.textPrimary, in: Capsule())
                        .buttonStyle(.plain)
                    }
                    Button("Düzenle") {
                        showQuickEditor = true
                    }
                    .foregroundStyle(CarTheme.textSecondary)
                } else {
                    Button {
                        showQuickEditor = true
                    } label: {
                        Label("Hızlı başlat kestirmesi oluştur", systemImage: "plus")
                            .foregroundStyle(CarTheme.textPrimary)
                    }
                }
            }
            .listRowBackground(CarTheme.surface)

            Section("Zamanlanmış Otomasyonlar") {
                let rules = store.automations.filter { $0.vin == store.currentVehicle?.vin }
                if rules.isEmpty {
                    Text("Henüz zamanlanmış otomasyon yok.")
                        .font(.subheadline)
                        .foregroundStyle(CarTheme.textSecondary)
                } else {
                    ForEach(rules) { rule in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(rule.time)
                                        .font(.headline.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(CarTheme.textPrimary)
                                    if let name = rule.name, !name.isEmpty {
                                        Text("· \(name)")
                                            .font(.subheadline)
                                            .foregroundStyle(CarTheme.textSecondary)
                                    }
                                }
                                Text(rule.actions.map(\.label).joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(CarTheme.textSecondary)
                                Text(rule.days.sorted().compactMap { dayNames.indices.contains($0) ? dayNames[$0] : nil }.joined(separator: " "))
                                    .font(.caption2)
                                    .foregroundStyle(CarTheme.textTertiary)
                            }
                            Spacer()
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { rule.enabled },
                                    set: { _ in store.toggleAutomation(id: rule.id) }
                                )
                            )
                            .labelsHidden()
                            .tint(CarTheme.charging)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editingRule = rule
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Sil", role: .destructive) {
                                store.deleteAutomation(id: rule.id)
                            }
                        }
                    }
                }
            }
            .listRowBackground(CarTheme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(CarTheme.background)
        .navigationTitle("Planlama")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showNewRuleSheet = true
                } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(CarTheme.textPrimary)
                }
            }
        }
        .sheet(isPresented: $showNewRuleSheet) {
            AutomationEditorSheet(rule: nil)
                .presentationDragIndicator(.visible)
                .presentationBackground(CarTheme.background)
        }
        .sheet(item: $editingRule) { rule in
            AutomationEditorSheet(rule: rule)
                .presentationDragIndicator(.visible)
                .presentationBackground(CarTheme.background)
        }
        .sheet(isPresented: $showQuickEditor) {
            QuickActionEditorSheet()
                .presentationDragIndicator(.visible)
                .presentationBackground(CarTheme.background)
        }
    }
}

private struct AutomationEditorSheet: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let rule: MgtAutomation?
    @State private var name = ""
    @State private var date = Date()
    @State private var selectedDays: Set<Int> = [1, 2, 3, 4, 5]
    @State private var actionType = "climate_on"
    @State private var temperature = 22
    @State private var targetSoc = 80

    private let dayItems: [(Int, String)] = [(1, "Pt"), (2, "Sa"), (3, "Ça"), (4, "Pe"), (5, "Cu"), (6, "Ct"), (0, "Pz")]

    var body: some View {
        NavigationStack {
            Form {
                Section("Genel") {
                    TextField("Ad (opsiyonel)", text: $name)
                    DatePicker("Saat", selection: $date, displayedComponents: .hourAndMinute)
                }
                .listRowBackground(CarTheme.surface)

                Section("Günler") {
                    HStack(spacing: 6) {
                        ForEach(dayItems, id: \.0) { idx, label in
                            let on = selectedDays.contains(idx)
                            Button(label) {
                                if on { selectedDays.remove(idx) } else { selectedDays.insert(idx) }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(on ? .black : CarTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(on ? CarTheme.textPrimary : CarTheme.surfacePressed, in: RoundedRectangle(cornerRadius: 8))
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowBackground(CarTheme.surface)

                Section("Eylem") {
                    Picker("Komut", selection: $actionType) {
                        Text("Klima aç").tag("climate_on")
                        Text("Klima kapat").tag("climate_off")
                        Text("Ön cam çöz").tag("defrost")
                        Text("Şarjı başlat").tag("charge_start")
                        Text("Şarjı durdur").tag("charge_stop")
                        Text("Hedef şarj").tag("target_soc")
                        Text("Pil ısıtma aç").tag("battery_heat_on")
                    }
                    if actionType == "climate_on" {
                        Stepper("Sıcaklık: \(temperature)°C", value: $temperature, in: 17...33)
                    } else if actionType == "target_soc" {
                        Stepper("Hedef: %\(targetSoc)", value: $targetSoc, in: 40...100, step: 10)
                    }
                }
                .listRowBackground(CarTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(CarTheme.background)
            .navigationTitle(rule == nil ? "Yeni Otomasyon" : "Düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("İptal") { dismiss() }
                        .foregroundStyle(CarTheme.textSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kaydet") {
                        let timeStr = CarFormatters.timeHHmm.string(from: date)
                        let action = MgtAutomationAction(
                            type: actionType,
                            temperature: actionType == "climate_on" ? temperature : nil,
                            targetSoc: actionType == "target_soc" ? targetSoc : nil
                        )
                        let updated = MgtAutomation(
                            id: rule?.id ?? 0,
                            userId: "local",
                            vin: store.currentVehicle?.vin ?? "",
                            name: name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name,
                            kind: actionType,
                            time: timeStr,
                            days: Array(selectedDays),
                            actions: [action],
                            conditions: [],
                            enabled: rule?.enabled ?? true,
                            lastFiredKey: nil,
                            createdAt: rule?.createdAt
                        )
                        store.saveAutomation(updated)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CarTheme.textPrimary)
                    .disabled(selectedDays.isEmpty)
                }
            }
            .onAppear {
                if let rule {
                    name = rule.name ?? ""
                    selectedDays = Set(rule.days)
                    if let parsed = CarFormatters.timeHHmm.date(from: rule.time) { date = parsed }
                    if let first = rule.actions.first {
                        actionType = first.type
                        temperature = first.temperature ?? 22
                        targetSoc = first.targetSoc ?? 80
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct QuickActionEditorSheet: View {
    @Environment(MgtAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = "Kış Hazırlığı"
    @State private var climateOn = true
    @State private var temp = 22
    @State private var defrost = false
    @State private var batteryHeat = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Ad") {
                    TextField("Kestirme adı", text: $name)
                }
                .listRowBackground(CarTheme.surface)

                Section("Eylemler") {
                    Toggle("Klima aç", isOn: $climateOn)
                    if climateOn {
                        Stepper("Sıcaklık: \(temp)°C", value: $temp, in: 17...33)
                    }
                    Toggle("Ön cam çöz", isOn: $defrost)
                    Toggle("Pil ısıtma aç", isOn: $batteryHeat)
                }
                .listRowBackground(CarTheme.surface)

                if store.quickAction != nil {
                    Section {
                        Button("Hızlı Başlat'ı Kaldır", role: .destructive) {
                            store.saveQuickAction(nil)
                            dismiss()
                        }
                    }
                    .listRowBackground(CarTheme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(CarTheme.background)
            .navigationTitle("Hızlı Başlat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("İptal") { dismiss() }
                        .foregroundStyle(CarTheme.textSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kaydet") {
                        var actions: [MgtAutomationAction] = []
                        if climateOn { actions.append(MgtAutomationAction(type: "climate_on", temperature: temp)) }
                        if defrost { actions.append(MgtAutomationAction(type: "defrost")) }
                        if batteryHeat { actions.append(MgtAutomationAction(type: "battery_heat_on")) }
                        store.saveQuickAction(actions.isEmpty ? nil : MgtQuickAction(name: name.isEmpty ? "Hızlı Başlat" : name, actions: actions))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CarTheme.textPrimary)
                }
            }
            .onAppear {
                if let q = store.quickAction {
                    name = q.name
                    climateOn = q.actions.contains(where: { $0.type == "climate_on" })
                    temp = q.actions.first(where: { $0.type == "climate_on" })?.temperature ?? 22
                    defrost = q.actions.contains(where: { $0.type == "defrost" })
                    batteryHeat = q.actions.contains(where: { $0.type == "battery_heat_on" })
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
