import SwiftUI

/// Panduan memasang automation Shortcuts supaya SideStore me-refresh AirDock tiap hari
/// tanpa perlu membuka SideStore.
struct RefreshGuideView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    Text("SideStore punya aksi Shortcuts **Refresh All Apps** yang jalan di background. Pasang sebagai automation harian, maka AirDock dan SideStore diperbarui sendiri tanpa perlu dibuka.")
                }

                Section("Langkah di iPad") {
                    step(1, "Buka aplikasi **Shortcuts** → tab **Automation** → **+** (New Automation).")
                    step(2, "Pilih **Time of Day**. Atur jam saat AirDock tidak dipakai, misalnya **03.00**, ulangi **Daily**.")
                    step(3, "Pilih **Run Immediately** (bukan \"Run After Confirmation\"), dan matikan **Notify When Run** kalau tidak mau notifikasi.")
                    step(4, "Tekan **Next** → **New Blank Automation** → **Add Action** → cari **SideStore** → **Refresh All Apps**.")
                    step(5, "Simpan. Uji sekali: buka automation itu lalu tekan ▶︎. Tanggal \"Terakhir diperbarui\" di AirDock harus berubah.")
                    Button {
                        if let url = URL(string: "shortcuts://") { openURL(url) }
                    } label: {
                        Label("Buka Shortcuts", systemImage: "arrow.up.forward.app")
                    }
                }

                Section {
                    bullet("**LocalDevVPN tetap menyala** dan iPad tersambung **Wi-Fi** pada jam itu. Refresh gagal lewat data seluler, dan dengan hotspot iPhone belum dites.")
                    bullet("**Jangan pakai pemicu \"Charger connected\".** Refresh memasang ulang AirDock, sehingga AirDock yang sedang jalan akan tertutup dan transfer terputus. Padahal kamu mencolok charger justru saat mau memakai AirDock.")
                    bullet("Kalau refresh lambat (lebih dari ±27 detik), SideStore mungkin minta dibuka untuk menyelesaikannya. Buka saja saat diminta.")
                    bullet("Refresh otomatis bawaan SideStore (Background App Refresh) tetap boleh aktif sebagai cadangan.")
                } header: {
                    Text("Penting")
                }

                Section {
                    Toggle("Automation harian sudah dipasang", isOn: $model.autoRefreshConfigured)
                } footer: {
                    Text("Kalau aktif, AirDock memberi tahu saat refresh terakhir lebih dari 36 jam lalu, artinya automation tidak berhasil jalan. Peringatan muncul jauh sebelum aplikasi kedaluwarsa.")
                }
            }
            .navigationTitle("Refresh otomatis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Selesai") { dismiss() }
                }
            }
        }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor))
            Text(text)
        }
        .padding(.vertical, 2)
    }

    private func bullet(_ text: LocalizedStringKey) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
        }
    }
}
