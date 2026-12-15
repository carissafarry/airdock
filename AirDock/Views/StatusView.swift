import SwiftUI
import AirDockCore

struct StatusView: View {
    @Environment(AppModel.self) private var model
    @State private var showPicker = false
    @State private var showSettings = false
    @State private var showRefreshGuide = false

    var body: some View {
        NavigationStack {
            List {
                if model.daysUntilExpiry != nil {
                    ExpirySection(showGuide: $showRefreshGuide)
                }
                serverSection
                if model.serverState.isRunning {
                    addressSection
                }
                ssdSection
                LogSection(events: model.events, onClear: model.clearLog)
                if model.daysUntilExpiry == nil {
                    Section {
                        Label("Tanggal kedaluwarsa aplikasi tidak diketahui (misalnya di Simulator).",
                              systemImage: "calendar.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("AirDock")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Pengaturan", systemImage: "gearshape")
                    }
                }
            }
            .refreshable { model.refresh() }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showRefreshGuide) {
                RefreshGuideView()
            }
            .sheet(isPresented: $showPicker) {
                FolderPicker { url in
                    model.selectFolder(url)
                }
                .ignoresSafeArea()
            }
        }
    }

    // MARK: Server

    private var serverSection: some View {
        Section {
            HStack(spacing: 16) {
                statusIcon
                VStack(alignment: .leading, spacing: 4) {
                    Text(serverTitle).font(.title3.weight(.semibold))
                    Text(serverSubtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if model.serverState.isRunning || model.serverState == .starting {
                    Button(role: .destructive) {
                        model.stopServer()
                    } label: {
                        Text("Stop").frame(minWidth: 80)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                } else {
                    Button {
                        model.startServer()
                    } label: {
                        Text("Start").frame(minWidth: 80)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!model.canStart)
                }
            }
            .padding(.vertical, 6)

            if let blocker = model.startBlocker, !model.serverState.isRunning {
                Label(blocker, systemImage: "info.circle")
                    .foregroundStyle(.orange)
            }
            if case .failed(let msg) = model.serverState {
                Label(msg, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
            if model.serverState.isRunning {
                if model.isKeepingAliveInBackground {
                    Label {
                        Text("Mode background aktif: boleh pindah aplikasi atau mengunci layar, server tetap jalan. Jangan tutup paksa AirDock dari app switcher. Baterai lebih boros, sambungkan ke charger kalau bisa.")
                    } icon: {
                        Image(systemName: "moon.circle.fill").foregroundStyle(.indigo)
                    }
                    .font(.subheadline)
                } else {
                    Label {
                        Text("Biarkan AirDock tetap terbuka di layar (Split View / Stage Manager dengan aplikasi lain boleh). Server berhenti kalau pindah ke aplikasi lain secara layar penuh. Nyalakan \"Mode background\" di Pengaturan supaya tetap jalan.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    }
                    .font(.subheadline)
                }
            }
        } header: {
            Text("Server")
        }
    }

    private var statusIcon: some View {
        let (name, color): (String, Color) = {
            switch model.serverState {
            case .running: return ("dot.radiowaves.left.and.right", .green)
            case .starting: return ("hourglass", .orange)
            case .stopped: return ("pause.circle", .secondary)
            case .failed: return ("exclamationmark.octagon", .red)
            }
        }()
        return Image(systemName: name)
            .font(.system(size: 30))
            .foregroundStyle(color)
            .frame(width: 44)
    }

    private var serverTitle: String {
        switch model.serverState {
        case .running: return "Server berjalan"
        case .starting: return "Menyalakan…"
        case .stopped: return "Server mati"
        case .failed: return "Server gagal"
        }
    }

    private var serverSubtitle: String {
        switch model.serverState {
        case .running(let port):
            let n = model.activeConnections
            return "Port \(port) · login: \(model.credentials?.username ?? "-")" + (n > 0 ? " · \(n) koneksi" : "")
        case .starting: return "Port \(model.port)"
        case .stopped: return "Tekan Start untuk membagikan SSD"
        case .failed: return "Periksa pesan di bawah"
        }
    }

    // MARK: Alamat

    private var addressSection: some View {
        Section {
            if model.addresses.isEmpty {
                Label("iPad belum tersambung ke Wi-Fi / hotspot.", systemImage: "wifi.slash")
                    .foregroundStyle(.orange)
            }
            ForEach(model.addresses) { a in
                AddressRow(title: a.kind.rawValue + " (\(a.interface))", url: model.url(for: a))
                if a.kind == .tailscale, let name = model.tailscaleNames[a.address] {
                    AddressRow(title: "Tailscale MagicDNS", url: model.url(forHost: name))
                }
            }
            if let host = model.hostName {
                AddressRow(title: "Nama host", url: model.url(forHost: host))
            }
        } header: {
            Text("Alamat")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("**Mac:** Finder → Go → Connect to Server (⌘K), masukkan alamat di atas, login dengan username dan password AirDock.")
                Text("**iPhone:** buka alamat di Safari untuk upload foto dan file.")
                Text("Hotspot iPhone biasanya memberi alamat 172.20.10.x. Tailscale (100.x) dipakai kalau beda jaringan.")
            }
            .font(.footnote)
        }
    }

    // MARK: SSD

    private var ssdSection: some View {
        Section {
            HStack(spacing: 16) {
                Image(systemName: ssdIcon)
                    .font(.system(size: 26))
                    .foregroundStyle(model.ssdStatus == .connected ? .green : (model.ssdStatus == .notSelected ? .secondary : .red))
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.ssdStatus.title).font(.headline)
                    if let name = model.folderName {
                        Text("Folder: \(name)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)

            if model.ssdStatus == .disconnected || model.ssdStatus == .wrongVolume {
                Label("Colok ulang SSD. Kalau status tidak pulih dalam beberapa detik, pilih ulang folder. Selama SSD tidak tersambung, server menolak semua penulisan (tidak ada yang ditulis ke iPad).",
                      systemImage: "externaldrive.badge.xmark")
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }

            if let free = model.freeBytes, let total = model.totalBytes, total > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Sisa ruang")
                        Spacer()
                        Text("\(Format.bytes(free)) dari \(Format.bytes(total))").foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(total - free), total: Double(total))
                        .tint(Double(free) / Double(total) < 0.1 ? .red : .accentColor)
                }
            }

            if let err = model.folderError {
                Label(err, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }

            Button {
                showPicker = true
            } label: {
                Label(model.folderName == nil ? "Pilih folder di SSD…" : "Ganti folder…", systemImage: "folder")
            }
        } header: {
            Text("SSD")
        } footer: {
            Text("Pilih folder di partisi APFS SSD. Partisi NTFS hanya bisa dibaca iPad.")
        }
    }

    private var ssdIcon: String {
        switch model.ssdStatus {
        case .connected: return "externaldrive.fill.badge.checkmark"
        case .notSelected: return "externaldrive"
        case .disconnected, .wrongVolume: return "externaldrive.badge.xmark"
        }
    }
}

private struct AddressRow: View {
    let title: String
    let url: String
    @State private var copied = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(url).font(.body.monospaced()).textSelection(.enabled)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = url
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Salin alamat")
        }
    }
}

private struct ExpirySection: View {
    @Environment(AppModel.self) private var model
    @Binding var showGuide: Bool

    var body: some View {
        let days = model.daysUntilExpiry ?? 0
        let warning = model.expiryWarning
        let broken = model.autoRefreshLooksBroken
        Section {
            HStack(spacing: 14) {
                Image(systemName: warning ? "exclamationmark.triangle.fill" : (broken ? "exclamationmark.arrow.circlepath" : "calendar"))
                    .font(.title2)
                    .foregroundStyle(warning ? .red : (broken ? .orange : .secondary))
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(days == 0 ? "Aplikasi sudah kedaluwarsa" : "Kedaluwarsa dalam \(days) hari")
                        .font(.headline)
                        .foregroundStyle(warning ? .red : .primary)
                    if let date = model.expirationDate {
                        Text(date.formatted(date: .complete, time: .shortened))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let last = model.lastRefreshDate {
                        Text("Terakhir diperbarui \(last.formatted(.relative(presentation: .named))) (\(last.formatted(date: .abbreviated, time: .shortened)))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)

            if warning {
                Label("Refresh otomatis belum berhasil. Buka SideStore dan ketuk penghitung hari di My Apps sebelum kedaluwarsa (butuh Wi-Fi dan LocalDevVPN). Kalau SideStore sendiri sudah kedaluwarsa, perlu Mac lagi.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.red)
            } else if broken {
                Label("Automation harian sepertinya tidak jalan: refresh terakhir lebih dari 36 jam lalu. Cek LocalDevVPN, Wi-Fi pada jam automation, dan automation di Shortcuts.",
                      systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }

            // Panduan SideStore hanya relevan kalau masa berlaku pendek (Apple ID gratis 7 hari)
            // atau sudah mendekati habis; dengan sertifikat yang masih lama, sembunyikan.
            if days <= 14 || model.autoRefreshConfigured {
                Button {
                    showGuide = true
                } label: {
                    Label(model.autoRefreshConfigured ? "Refresh otomatis: aktif (lihat panduan)" : "Atur refresh otomatis…",
                          systemImage: "arrow.triangle.2.circlepath")
                }
            }
        } header: {
            Text("Masa berlaku")
        }
    }
}

private struct LogSection: View {
    let events: [ServerEvent]
    let onClear: () -> Void

    var body: some View {
        Section {
            if events.isEmpty {
                Text("Belum ada aktivitas").foregroundStyle(.secondary)
            }
            ForEach(events.prefix(50)) { e in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon(e))
                        .foregroundStyle(e.success ? Color.accentColor : .red)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.path.isEmpty ? e.kind.rawValue : "\(e.kind.rawValue): \(e.path)")
                            .lineLimit(2)
                        Text(detail(e)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(e.date.formatted(date: .omitted, time: .standard))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        } header: {
            HStack {
                Text("Aktivitas terakhir")
                Spacer()
                if !events.isEmpty {
                    Button("Bersihkan", action: onClear).font(.caption)
                }
            }
        }
    }

    private func icon(_ e: ServerEvent) -> String {
        switch e.kind {
        case .upload: return "arrow.up.circle"
        case .download: return "arrow.down.circle"
        case .createFolder: return "folder.badge.plus"
        case .delete: return "trash"
        case .move: return "arrow.right.circle"
        case .copy: return "doc.on.doc"
        case .authFailed: return "lock.trianglebadge.exclamationmark"
        case .rejected: return "hand.raised"
        case .error: return "exclamationmark.triangle"
        case .info: return "info.circle"
        }
    }

    private func detail(_ e: ServerEvent) -> String {
        var parts: [String] = []
        if let d = e.detail { parts.append(d) }
        if let b = e.bytes, b > 0 { parts.append(Format.bytes(Int64(b))) }
        if let t = e.duration, t > 0.5, let b = e.bytes, b > 0 {
            parts.append(Format.bytes(Int64(Double(b) / t)) + "/s")
        }
        parts.append(e.remote)
        return parts.joined(separator: " · ")
    }
}

enum Format {
    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}
