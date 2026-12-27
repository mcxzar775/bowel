import Foundation
import NetworkExtension

// The tunnel as the Flutter app's CoreHost drove it (mobile/flutter/ios/Runner/CoreHost.swift):
// one NETunnelProviderManager for the extension, saved once, which is when
// iOS asks the user, and loaded again after saving or starting it fails.

/// The App Group the app and the extension share (their entitlements).
let groupID = "group.com.willingforce.bowel"

/// Where the Flutter app kept its choices, in the app's own UserDefaults
/// (mobile/flutter/ios/Runner/ShellController.swift).
let flutterPrefsKey = "bowel.prefs"

/// Where Keep's data is, in the app's own UserDefaults.
let keptKey = "bowel.kept"

/// The App Group that actually exists after signing. Sideload tools rewrite
/// the bundle id; the injected group is then group.<app id>, not the default.
func resolvedGroupID() -> String {
    var candidates: [String] = []
    if let id = Bundle.main.bundleIdentifier {
        candidates.append("group." + id)
    }
    candidates.append(groupID)
    var seen = Set<String>()
    for g in candidates where seen.insert(g).inserted {
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) != nil {
            return g
        }
    }
    return candidates[0]
}

/// The PacketTunnel.appex identifier as signed, which 全能签 may rename.
func tunnelPluginID() -> String {
    if let dir = Bundle.main.builtInPlugInsURL,
       let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
        for u in urls where u.pathExtension == "appex" {
            if let id = Bundle(url: u)?.bundleIdentifier, !id.isEmpty {
                return id
            }
        }
    }
    return (Bundle.main.bundleIdentifier ?? "com.willingforce.bowel") + ".tunnel"
}

func makeVPN() throws -> any VPN { TunnelVPN() }

final class TunnelVPN: VPN, @unchecked Sendable {
    private let lock = NSLock()
    private var manager: NETunnelProviderManager?
    /// Set by stop: a disconnect then has no reason to give.
    private var stopAsked = false
    /// Whether the tunnel was seen connecting or up since it was last off.
    private var live = false

    /// The extension's identifier: the appex in this bundle, else the app's and ".tunnel".
    private var tunnelID: String { tunnelPluginID() }

    func groupDir() -> String {
        #if targetEnvironment(simulator)
            return "" // no App Group without signing, and no tunnel to share it with
        #else
            guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: resolvedGroupID()) else { return "" }
            #if os(tvOS)
                // The tunnel looks there too (PacketTunnelProvider.swift).
                return group.appendingPathComponent("Library/Caches/Bowel").path
            #else
                return group.path
            #endif
        #endif
    }

    func keep(data: Data) {
        if data.isEmpty {
            UserDefaults.standard.removeObject(forKey: keptKey)
        } else {
            UserDefaults.standard.set(data, forKey: keptKey)
        }
    }

    func kept() -> Data { UserDefaults.standard.data(forKey: keptKey) ?? Data() }

    func start(onDemand: Bool) async throws {
        lock.withLock { stopAsked = false }
        #if !targetEnvironment(simulator)
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: resolvedGroupID()) == nil {
            throw NSError(domain: "bowel", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "签名没有 App Group，VPN 扩展无法启动。全能签请导入 entitlements.plist，主应用和 PacketTunnel 插件用同一份；插件 Bundle ID 必须是 主应用ID.tunnel；证书要包含 packet-tunnel-provider。",
            ])
        }
        if Bundle.main.builtInPlugInsURL == nil {
            throw NSError(domain: "bowel", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "安装包里没有 VPN 插件 PacketTunnel。全能签签名时不要删 PlugIns。",
            ])
        }
        #endif
        let m = try await saved(onDemand: onDemand)
        try m.connection.startVPNTunnel()
    }

    func stop() async throws {
        lock.withLock { stopAsked = true }
        guard let m = try await loaded() else { return }
        if m.isOnDemandEnabled {
            // iOS would otherwise connect it straight back.
            m.isOnDemandEnabled = false
            try await m.saveToPreferences()
        }
        m.connection.stopVPNTunnel()
    }

    func status() async throws -> String {
        guard let m = try await loaded() else { return "off" }
        let status = Self.word(m.connection.status)
        if status != "off" { lock.withLock { live = true } }
        return status
    }

    func onStatus(f: @escaping @Sendable (String, String) -> Void) -> any Closer {
        let token = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: nil) { [weak self] note in
            guard let self, let session = note.object as? NETunnelProviderSession else { return }
            let status = session.status, word = Self.word(status)
            // Saving the configuration, which start does first, has the system
            // say again that the VPN is off, with the last disconnect's error.
            // Taken for this start's failure it put takeover off, and the
            // tunnel then started on a config without TUN and failed itself,
            // at every try. Off counts once the tunnel was on its way up, or
            // when asked for.
            let (asked, news) = self.lock.withLock {
                let news = word != "off" || self.live || self.stopAsked
                self.live = word != "off"
                return (self.stopAsked, news)
            }
            guard news else { return }
            guard status == .disconnected, !asked else {
                f(word, "")
                return
            }
            session.fetchLastDisconnectError { error in
                f("off", error?.localizedDescription ?? "")
            }
        }
        return NativeCloser { NotificationCenter.default.removeObserver(token) }
    }

    /// What the Flutter app's ShellController kept: a dictionary of strings.
    func flutterPrefs() -> String {
        guard let all = UserDefaults.standard.dictionary(forKey: flutterPrefsKey) else { return "" }
        let strings = all.compactMapValues { $0 as? String }
        guard !strings.isEmpty, let data = try? JSONSerialization.data(withJSONObject: strings) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func forgetFlutterPrefs() {
        UserDefaults.standard.removeObject(forKey: flutterPrefsKey)
    }

    /// The saved configuration, nil when there is none yet.
    private func loaded() async throws -> NETunnelProviderManager? {
        if let m = lock.withLock({ manager }) { return m }
        let wanted = tunnelID
        let all = try await NETunnelProviderManager.loadAllFromPreferences()
        let m = all.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == wanted } ?? all.first
        lock.withLock { manager = m }
        return m
    }

    /// The configuration, saved and loaded again: saving is what makes iOS
    /// ask the user the first time, and starting fails until it is loaded.
    private func saved(onDemand: Bool) async throws -> NETunnelProviderManager {
        let wanted = tunnelID
        let all = try await NETunnelProviderManager.loadAllFromPreferences()
        let m = all.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == wanted }
            ?? all.first
            ?? NETunnelProviderManager()
        let proto = m.protocolConfiguration as? NETunnelProviderProtocol ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = wanted
        proto.serverAddress = "Bowel"
        proto.providerConfiguration = ["groupID": resolvedGroupID()]
        m.protocolConfiguration = proto
        m.localizedDescription = "Bowel"
        m.isEnabled = true
        // 断线后自动接管, as the Flutter app's CoreHost set it: connect
        // whenever there is a network, until stop takes it away.
        m.isOnDemandEnabled = onDemand
        m.onDemandRules = onDemand ? [NEOnDemandRuleConnect()] : nil
        try await m.saveToPreferences()
        try await m.loadFromPreferences()
        lock.withLock { manager = m }
        return m
    }

    private static func word(_ s: NEVPNStatus) -> String {
        switch s {
        case .connected: return "on"
        case .connecting, .reasserting: return "connecting"
        case .disconnecting: return "disconnecting"
        default: return "off"
        }
    }
}
