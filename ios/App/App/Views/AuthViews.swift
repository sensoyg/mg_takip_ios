import SwiftUI

struct AuthEntryView: View {
    var isModal: Bool = false

    @Environment(MgtAppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable, Identifiable {
        case local = "iSmart Yerel"
        case server = "Sunucu"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .local
    @State private var region: MgtRegion = .tr
    @State private var useEmail = true
    @State private var phoneCountryCode = "+90"
    @State private var username = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var isRegistering = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header

                    Picker("Bağlantı modu", selection: $mode) {
                        ForEach(Mode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: mode) {
                        errorMessage = nil
                    }

                    if mode == .local {
                        localForm
                    } else {
                        serverForm
                    }

                    if let errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(CarTheme.warning)
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(CarTheme.warning)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .carSurface(cornerRadius: 12, strokeColor: CarTheme.warning.opacity(0.32))
                    }

                    primarySubmitButton

                    VStack(spacing: 12) {
                        CarHairline()

                        Button {
                            store.startDemoMode()
                            if isModal { dismiss() }
                        } label: {
                            HStack {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 14, weight: .medium))
                                Text("Hesapsız demo aracını dene")
                                    .font(.subheadline.weight(.medium))
                            }
                            .foregroundStyle(CarTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .carSurface(cornerRadius: 14)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)

                    Text("Bağımsız istemci · Bilgileriniz iOS Keychain içinde şifreli tutulur.")
                        .font(.caption)
                        .foregroundStyle(CarTheme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
            }
            .scrollIndicators(.hidden)
            .background(CarTheme.background)
            .toolbar {
                if isModal {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Kapat") { dismiss() }
                            .foregroundStyle(CarTheme.textPrimary)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image("mg4_hero")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 150)
                .padding(.vertical, 6)

            VStack(alignment: .leading, spacing: 6) {
                Text("MG Takip")
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(CarTheme.textPrimary)
                Text(mode == .local
                     ? "MG iSmart hesabınızla doğrudan telefondan bağlanın. Sunucu gerekmez."
                     : "mgtakip.online hesabınızla senkronize bağlanın.")
                    .font(.subheadline)
                    .foregroundStyle(CarTheme.textSecondary)
            }
        }
    }

    private var localForm: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Bölge")
                    .font(.subheadline)
                    .foregroundStyle(CarTheme.textSecondary)
                Spacer()
                Picker("Bölge", selection: $region) {
                    ForEach(MgtRegion.allCases) { r in
                        Text(r.label).tag(r)
                    }
                }
                .tint(CarTheme.textPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .carSurface(cornerRadius: 12)

            Picker("Giriş türü", selection: $useEmail) {
                Text("E-posta").tag(true)
                Text("Telefon").tag(false)
            }
            .pickerStyle(.segmented)

            if !useEmail {
                HStack(spacing: 10) {
                    TextField("+90", text: $phoneCountryCode)
                        .keyboardType(.phonePad)
                        .foregroundStyle(CarTheme.textPrimary)
                        .padding(14)
                        .frame(width: 78)
                        .carSurface(cornerRadius: 12)

                    TextField("5XX XXX XX XX", text: $username)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                        .foregroundStyle(CarTheme.textPrimary)
                        .padding(14)
                        .carSurface(cornerRadius: 12)
                }
            } else {
                TextField("iSmart e-posta", text: $username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .foregroundStyle(CarTheme.textPrimary)
                    .padding(14)
                    .carSurface(cornerRadius: 12)
            }

            SecureField("iSmart şifresi", text: $password)
                .textContentType(.password)
                .foregroundStyle(CarTheme.textPrimary)
                .padding(14)
                .carSurface(cornerRadius: 12)
        }
    }

    private var serverForm: some View {
        VStack(spacing: 14) {
            TextField("MG Takip e-posta", text: $username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.emailAddress)
                .foregroundStyle(CarTheme.textPrimary)
                .padding(14)
                .carSurface(cornerRadius: 12)

            SecureField("Şifre", text: $password)
                .textContentType(isRegistering ? .newPassword : .password)
                .foregroundStyle(CarTheme.textPrimary)
                .padding(14)
                .carSurface(cornerRadius: 12)

            if isRegistering {
                SecureField("Şifre tekrar", text: $confirmPassword)
                    .textContentType(.newPassword)
                    .foregroundStyle(CarTheme.textPrimary)
                    .padding(14)
                    .carSurface(cornerRadius: 12)
            }

            Button {
                withAnimation(CarTheme.quickSpring) {
                    isRegistering.toggle()
                    errorMessage = nil
                }
            } label: {
                Text(isRegistering ? "Zaten hesabım var · Giriş yap" : "Hesabın yok mu? Kayıt ol")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(CarTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .buttonStyle(.plain)
        }
    }

    private var primarySubmitButton: some View {
        Button {
            Task { await submit() }
        } label: {
            Group {
                if isSubmitting {
                    ProgressView()
                        .tint(.black)
                } else {
                    Text(mode == .local ? "Bağlan" : (isRegistering ? "Kayıt Ol" : "Giriş Yap"))
                        .font(.body.weight(.semibold))
                }
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(CarTheme.textPrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting || username.isEmpty || password.isEmpty)
        .opacity((username.isEmpty || password.isEmpty) ? 0.45 : 1.0)
    }

    private func submit() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            if mode == .local {
                try await store.connectLocalIsmart(
                    region: region,
                    username: username,
                    password: password,
                    isEmail: useEmail,
                    phoneCountryCode: phoneCountryCode
                )
                if isModal { dismiss() }
            } else if isRegistering {
                let pending = try await store.registerServer(email: username, password: password, confirm: confirmPassword)
                if pending {
                    errorMessage = "Kaydınız alındı. Yönetici onayı sonrası giriş yapabilirsiniz."
                } else if isModal {
                    dismiss()
                }
            } else {
                try await store.loginServer(email: username, password: password)
                if isModal { dismiss() }
            }
        } catch {
            errorMessage = error.localizedDescription
            CarHaptics.error()
        }
    }
}
