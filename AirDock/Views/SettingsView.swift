import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var portText = ""
    @State private var filterJunk = true
    @State private var backgroundMode = false
    @State private var mediaDates = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                    SecureField(model.credentials == nil ? "Password" : "Password baru (kosongkan kalau tidak diganti)",
                                text: $password)
                        .textContentType(.newPassword)
                    SecureField("Ulangi password", text: $confirm)
                        .textContentType(.newPassword)
                } header: {
                    Text("Login")
                } footer: {
                    Text("Wajib. Dipakai Finder di Mac dan Safari di iPhone. Gunakan password minimal 8 karakter; jaringan bisa berupa Wi-Fi umum. Kalau username diganti, password harus diisi ulang.")
                }

                Section {
                    TextField("Port", text: $portText)
                        .keyboardType(.numberPad)
                } header: {
                    Text("Port")
                } footer: {
                    Text("Default 8080. Alamat jadi http://<ip-ipad>:<port>/")
                }

                Section {
                    Toggle("Mode background", isOn: $backgroundMode)
                } footer: {
                    Text("Server tetap jalan saat pindah aplikasi atau layar terkunci, dengan memutar audio senyap (tidak mengganggu musik/video lain). Baterai lebih boros. iPadOS tetap bisa menutup AirDock kalau memori penuh; menutup paksa AirDock dari app switcher juga menghentikan server.")
                }

                Section {
                    Toggle("Tanggal file = tanggal foto/video diambil", isOn: $mediaDates)
                } footer: {
                    Text("Finder dan Image Capture tidak mengirim tanggal file, jadi tanggalnya jadi hari ini. Kalau aktif, AirDock mengambil tanggal dari metadata foto/video (EXIF / QuickTime). Upload dari halaman web memakai tanggal file aslinya.")
                }

                Section {
                    Toggle("Saring file sampah macOS", isOn: $filterJunk)
                } footer: {
                    Text("Jangan simpan file ._* (AppleDouble) dan .DS_Store yang dibuat Finder ke SSD.")
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }

                Section {
                    LabeledContent("Versi", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-")
                    if let d = model.expirationDate {
                        LabeledContent("Kedaluwarsa", value: d.formatted(date: .abbreviated, time: .shortened))
                    }
                } header: {
                    Text("Tentang")
                }
            }
            .navigationTitle("Pengaturan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") { save() }
                }
            }
            .onAppear {
                username = model.credentials?.username ?? ""
                portText = String(model.port)
                filterJunk = model.filterJunk
                backgroundMode = model.backgroundMode
                mediaDates = model.mediaDates
            }
        }
    }

    private func save() {
        let user = username.trimmingCharacters(in: .whitespaces)
        guard !user.isEmpty, !user.contains(":") else {
            error = "Username tidak boleh kosong atau mengandung titik dua."
            return
        }
        guard let port = Int(portText), (1024...65535).contains(port) else {
            error = "Port harus angka antara 1024 dan 65535."
            return
        }
        let userChanged = user != model.credentials?.username
        let needsPassword = model.credentials == nil || userChanged
        if needsPassword || !password.isEmpty {
            guard password.count >= 8 else {
                error = "Password minimal 8 karakter."
                return
            }
            guard password == confirm else {
                error = "Ulangan password tidak sama."
                return
            }
        }

        let settingsChanged = port != model.port || filterJunk != model.filterJunk || mediaDates != model.mediaDates
        model.port = port
        model.filterJunk = filterJunk
        model.mediaDates = mediaDates
        model.backgroundMode = backgroundMode
        if !password.isEmpty {
            guard model.saveCredentials(username: user, password: password) else {
                error = "Gagal menyimpan ke Keychain."
                return
            }
        } else if settingsChanged {
            model.applySettings()
        }
        dismiss()
    }
}
