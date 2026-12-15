import Foundation
import SwiftUI
import UIKit
import AirDockCore

@MainActor
@Observable
final class AppModel {
    enum ServerState: Equatable {
        case stopped
        case starting
        case running(port: UInt16)
        case failed(String)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    enum SSDStatus: Equatable {
        case notSelected
        case connected
        case disconnected
        case wrongVolume

        var title: String {
            switch self {
            case .notSelected: return "Belum ada folder dipilih"
            case .connected: return "SSD tersambung"
            case .disconnected: return "SSD tidak tersambung"
            case .wrongVolume: return "Folder tidak berada di SSD yang dipilih"
            }
        }
    }

    // MARK: Pengaturan

    var port: Int = UserDefaults.standard.object(forKey: "port") as? Int ?? 8080 {
        didSet { UserDefaults.standard.set(port, forKey: "port") }
    }
    var filterJunk: Bool = UserDefaults.standard.object(forKey: "filterJunk") as? Bool ?? true {
        didSet { UserDefaults.standard.set(filterJunk, forKey: "filterJunk") }
    }
    /// Tanggal file foto/video di SSD = tanggal diambil (dari metadata), bukan tanggal import.
    var mediaDates: Bool = UserDefaults.standard.object(forKey: "mediaDates") as? Bool ?? true {
        didSet { UserDefaults.standard.set(mediaDates, forKey: "mediaDates") }
    }
    /// Tetap jalan saat pindah aplikasi / layar terkunci, lewat audio senyap. Default mati.
    var backgroundMode: Bool = UserDefaults.standard.bool(forKey: "backgroundMode") {
        didSet {
            UserDefaults.standard.set(backgroundMode, forKey: "backgroundMode")
            syncBackgroundKeeper()
        }
    }
    private(set) var credentials: Credentials? = CredentialStore.load()

    // MARK: Status

    private(set) var serverState: ServerState = .stopped
    private(set) var ssdStatus: SSDStatus = .notSelected
    private(set) var folderName: String?
    private(set) var freeBytes: Int64?
    private(set) var totalBytes: Int64?
    private(set) var addresses: [InterfaceAddress] = []
    private(set) var tailscaleNames: [String: String] = [:]
    private(set) var hostName: String?
    private(set) var events: [ServerEvent] = []
    private(set) var activeConnections = 0
    private var provisioning = ProvisioningInfo.read()
    var expirationDate: Date? { provisioning?.expires }
    /// Waktu SideStore (atau Xcode) terakhir memasang ulang AirDock.
    var lastRefreshDate: Date? { provisioning?.created }
    /// Pengguna sudah memasang automation "Refresh All Apps" harian di Shortcuts.
    var autoRefreshConfigured: Bool = UserDefaults.standard.bool(forKey: "autoRefreshConfigured") {
        didSet { UserDefaults.standard.set(autoRefreshConfigured, forKey: "autoRefreshConfigured") }
    }
    var folderError: String?

    /// Pengguna menekan Start (dan belum Stop). Dipakai untuk menyalakan ulang setelah kembali ke foreground.
    private(set) var wantsRunning = false

    private let folders = FolderAccess()
    private let root = SwitchableRoot()
    private var guarded: GuardedRoot?
    private var server: HTTPServer?
    private var timer: Timer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var lookupInFlight = Set<String>()
    private let keeper = BackgroundKeeper()
    /// Audio senyap sedang aktif, jadi server tetap jalan di background.
    var isKeepingAliveInBackground: Bool { keeper.isActive }

    init() {
        #if targetEnvironment(simulator)
        applySimulatorDebugArguments()
        #endif
        folderName = folders.selection?.displayName ?? debugRoot?.lastPathComponent
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: Folder SSD

    func selectFolder(_ url: URL) {
        do {
            try folders.select(url)
            folderError = nil
            folderName = folders.selection?.displayName
            guarded = nil
            root.set(nil)
            refresh()
        } catch {
            folderError = error.localizedDescription
        }
    }

    /// Cek ulang SSD, alamat jaringan, dan sisa ruang. Dipanggil berkala.
    func refresh() {
        refreshSSD()
        refreshAddresses()
        activeConnections = server?.activeConnectionCount ?? 0
    }

    private func refreshSSD() {
        if let debugRoot {
            let g = GuardedRoot(url: debugRoot, expectedVolume: nil, forbiddenVolume: nil)
            if (try? g.currentRoot()) != nil {
                guarded = g
                root.set(g)
                ssdStatus = .connected
                updateSpace(debugRoot)
            } else {
                root.set(nil)
                ssdStatus = .disconnected
                freeBytes = nil
            }
            return
        }
        guard let selection = folders.selection else {
            ssdStatus = .notSelected
            root.set(nil)
            freeBytes = nil
            return
        }
        // Pakai root yang sudah aktif kalau masih valid.
        if let guarded {
            guarded.invalidate()
            do {
                _ = try guarded.currentRoot()
                ssdStatus = .connected
                updateSpace(guarded.url)
                return
            } catch let error as RootError {
                // SSD dicabut: lepas akses supaya bookmark di-resolve ulang saat dicolok lagi.
                ssdStatus = error == .wrongVolume ? .wrongVolume : .disconnected
                self.guarded = nil
                root.set(nil)
                folders.stopAccess()
                freeBytes = nil
                return
            } catch {
                return
            }
        }
        guard let url = folders.resolve() else {
            ssdStatus = .disconnected
            root.set(nil)
            freeBytes = nil
            return
        }
        let g = GuardedRoot(url: url, expectedVolume: selection.volume, forbiddenVolume: FolderAccess.internalVolume)
        do {
            _ = try g.currentRoot()
            guarded = g
            root.set(g)
            ssdStatus = .connected
            updateSpace(url)
        } catch {
            ssdStatus = (error as? RootError) == .wrongVolume ? .wrongVolume : .disconnected
            folders.stopAccess()
            root.set(nil)
        }
    }

    private func updateSpace(_ url: URL) {
        var u = url
        u.removeAllCachedResourceValues()
        let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        freeBytes = v?.volumeAvailableCapacity.map(Int64.init)
        totalBytes = v?.volumeTotalCapacity.map(Int64.init)
    }

    private func refreshAddresses() {
        let list = NetworkInterfaces.current()
        if list != addresses { addresses = list }
        let host = ProcessInfo.processInfo.hostName
        hostName = (host.isEmpty || host == "localhost") ? nil : host
        // Nama MagicDNS Tailscale lewat reverse DNS (kalau Tailscale aktif dengan MagicDNS).
        for a in list where a.kind == .tailscale && !a.isIPv6 && tailscaleNames[a.address] == nil
            && !lookupInFlight.contains(a.address) {
            let address = a.address
            lookupInFlight.insert(address)
            Task.detached(priority: .utility) {
                let name = NetworkInterfaces.reverseLookup(address)
                await MainActor.run {
                    self.lookupInFlight.remove(address)
                    if let name { self.tailscaleNames[address] = name }
                }
            }
        }
    }

    // MARK: Kredensial

    func saveCredentials(username: String, password: String) -> Bool {
        let c = Credentials(username: username, password: password)
        guard c.isValid, CredentialStore.save(c) else { return false }
        credentials = c
        restartIfRunning()
        return true
    }

    func applySettings() {
        restartIfRunning()
    }

    private func restartIfRunning() {
        guard serverState.isRunning || serverState == .starting else { return }
        stopServer(userInitiated: false)
        startServer()
    }

    // MARK: Server

    private var hasFolder: Bool { folders.selection != nil || debugRoot != nil }

    var canStart: Bool {
        credentials?.isValid == true && hasFolder
    }

    var startBlocker: String? {
        if credentials?.isValid != true { return "Atur username dan password dulu (F8: server tidak boleh tanpa login)." }
        if !hasFolder { return "Pilih folder di SSD dulu." }
        return nil
    }

    func startServer() {
        guard let credentials, credentials.isValid else {
            serverState = .failed("Atur username dan password dulu.")
            return
        }
        guard hasFolder else {
            serverState = .failed("Pilih folder di SSD dulu.")
            return
        }
        guard (1...65535).contains(port) else {
            serverState = .failed("Port harus antara 1 dan 65535.")
            return
        }
        wantsRunning = true
        server?.stop()
        let handler = WebDAVHandler(rootProvider: root, credentials: credentials,
                                    options: .init(filterJunk: filterJunk, mediaDates: mediaDates))
        handler.onEvent = { [weak self] event in
            Task { @MainActor in self?.append(event) }
        }
        let server = HTTPServer(port: UInt16(port), handler: handler)
        server.onRejectedConnection = { [weak self] remote in
            Task { @MainActor in
                self?.append(ServerEvent(kind: .rejected, path: "", detail: "Bukan alamat jaringan lokal",
                                         remote: remote, success: false))
            }
        }
        server.onFailure = { [weak self] msg in
            Task { @MainActor in self?.serverDied(msg) }
        }
        self.server = server
        serverState = .starting
        Task {
            do {
                let p = try await server.start()
                guard self.server === server else { return }
                serverState = .running(port: p)
                UIApplication.shared.isIdleTimerDisabled = true
                syncBackgroundKeeper()
            } catch {
                guard self.server === server else { return }
                serverState = .failed(error.localizedDescription)
                self.server = nil
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    }

    func stopServer(userInitiated: Bool = true) {
        if userInitiated { wantsRunning = false }
        server?.stop()
        server = nil
        serverState = .stopped
        UIApplication.shared.isIdleTimerDisabled = false
        keeper.stop()
    }

    private func serverDied(_ message: String) {
        server?.stop()
        server = nil
        serverState = .failed("Server berhenti: \(message)")
        UIApplication.shared.isIdleTimerDisabled = false
        keeper.stop()
    }

    private func append(_ event: ServerEvent) {
        events.insert(event, at: 0)
        if events.count > 200 { events.removeLast(events.count - 200) }
    }

    func clearLog() {
        events.removeAll()
    }

    // MARK: Siklus aplikasi (F6)

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            endBackgroundTask()
            refresh()
            if wantsRunning && !serverState.isRunning && serverState != .starting {
                startServer()
            }
        case .background:
            guard server != nil else { return }
            if keeper.isActive {
                // Mode background: audio senyap menjaga aplikasi tetap hidup, server jalan terus.
                append(ServerEvent(kind: .info, path: "", detail: "AirDock di background, server tetap jalan",
                                   remote: "iPad", success: true))
                return
            }
            // iPadOS memberi waktu singkat di background; pakai untuk menyelesaikan transfer yang
            // sedang berjalan, lalu hentikan server dengan rapi.
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "AirDock server") { [weak self] in
                Task { @MainActor in
                    self?.suspendServer()
                }
            }
        default:
            break
        }
    }

    private func suspendServer() {
        server?.stop()
        server = nil
        serverState = .stopped
        UIApplication.shared.isIdleTimerDisabled = false
        keeper.stop()
        append(ServerEvent(kind: .error, path: "", detail: "Server berhenti karena AirDock pindah ke background",
                           remote: "iPad", success: false))
        endBackgroundTask()
    }

    /// Nyalakan audio senyap hanya kalau mode background aktif dan server berjalan.
    private func syncBackgroundKeeper() {
        keeper.onFailure = { [weak self] msg in
            self?.append(ServerEvent(kind: .error, path: "", detail: msg, remote: "iPad", success: false))
        }
        if backgroundMode && serverState.isRunning {
            keeper.start()
        } else {
            keeper.stop()
        }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    // MARK: Debug simulator

    /// Hanya di Simulator: folder Mac sebagai root, karena Simulator tidak punya SSD eksternal.
    private var debugRoot: URL?

    #if targetEnvironment(simulator)
    /// Argumen peluncuran untuk tes otomatis di Simulator:
    /// `-debugRoot /path -debugUser u -debugPassword p -debugAutoStart YES`
    private func applySimulatorDebugArguments() {
        let d = UserDefaults.standard
        if let path = d.string(forKey: "debugRoot") {
            debugRoot = URL(fileURLWithPath: path)
        }
        if let user = d.string(forKey: "debugUser"), let pass = d.string(forKey: "debugPassword") {
            let c = Credentials(username: user, password: pass)
            CredentialStore.save(c)
            credentials = c
        }
        // `-debugRefreshAgeHours 40`: profil tiruan yang dibuat 40 jam lalu, berlaku 7 hari.
        if provisioning == nil, d.object(forKey: "debugRefreshAgeHours") != nil {
            let created = Date().addingTimeInterval(-d.double(forKey: "debugRefreshAgeHours") * 3600)
            provisioning = ProvisioningInfo(created: created, expires: created.addingTimeInterval(7 * 86400))
        }
        if d.bool(forKey: "debugAutoStart") {
            Task { @MainActor in self.startServer() }
        }
    }
    #endif

    // MARK: Kedaluwarsa (F9)

    var daysUntilExpiry: Int? {
        guard let expirationDate else { return nil }
        let secs = expirationDate.timeIntervalSinceNow
        return secs <= 0 ? 0 : Int((secs / 86400).rounded(.up))
    }

    var expiryWarning: Bool {
        guard let d = daysUntilExpiry else { return false }
        return d <= 2
    }

    /// Automation harian aktif, tapi refresh terakhir lebih dari 36 jam lalu: automation gagal jalan.
    var autoRefreshLooksBroken: Bool {
        guard autoRefreshConfigured, let last = lastRefreshDate else { return false }
        return Date().timeIntervalSince(last) > 36 * 3600
    }

    /// Alamat untuk ditampilkan: `http://alamat:port/`.
    func url(for address: InterfaceAddress) -> String {
        let p: UInt16
        if case .running(let rp) = serverState { p = rp } else { p = UInt16(clamping: port) }
        return "http://\(address.urlHost):\(p)/"
    }

    func url(forHost host: String) -> String {
        let p: UInt16
        if case .running(let rp) = serverState { p = rp } else { p = UInt16(clamping: port) }
        return "http://\(host):\(p)/"
    }
}
