import Foundation
import Observation
import ServiceManagement

enum Theme: String, CaseIterable {
    case system = "跟随系统", light = "浅色", dark = "深色"
}

@MainActor @Observable
final class Preferences {
    private let defaults: UserDefaults?
    static let intervals = [1, 2, 5]
    var interval: Int {
        didSet {
            defaults?.set(interval, forKey: "interval")
            intervalChanged?()
        }
    }
    var theme: Theme {
        didSet {
            defaults?.set(theme.rawValue, forKey: "theme")
            themeChanged?()
        }
    }
    private var hidden: Set<String>
    @ObservationIgnored var intervalChanged: (() -> Void)?
    @ObservationIgnored var themeChanged: (() -> Void)?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        let stored = defaults?.integer(forKey: "interval") ?? 1
        interval = Self.intervals.contains(stored) ? stored : 1
        theme = Theme(rawValue: defaults?.string(forKey: "theme") ?? "") ?? .system
        // Session mount IDs can be reused for a different disk after relaunch.
        let saved = defaults?.stringArray(forKey: "hiddenVolumes") ?? []
        hidden = Set(saved.filter { $0.hasPrefix("uuid:") })
    }

    func shows(_ volume: Volume) -> Bool { !hidden.contains(volume.id) }

    func show(_ volume: Volume, _ visible: Bool) {
        if visible { hidden.remove(volume.id) } else { hidden.insert(volume.id) }
        if volume.persistent {
            defaults?.set(hidden.filter { $0.hasPrefix("uuid:") }.sorted(), forKey: "hiddenVolumes")
        }
    }

    func discardUnmounted(_ volumes: [Volume]) {
        guard hidden.contains(where: { !$0.hasPrefix("uuid:") }) else { return }
        let mounted = Set(volumes.map(\.id))
        let retained = hidden.filter { $0.hasPrefix("uuid:") || mounted.contains($0) }
        if retained != hidden { hidden = retained }
    }
}

enum LoginStatus: Equatable {
    case disabled, enabled, pending, unavailable
}

@MainActor
protocol LoginService {
    var status: LoginStatus { get }
    func setEnabled(_ enabled: Bool) async throws
    func openSettings()
}

struct MacLoginService: LoginService {
    var status: LoginStatus {
        switch SMAppService.mainApp.status {
        case .notRegistered: .disabled
        case .enabled: .enabled
        case .requiresApproval: .pending
        default: .unavailable
        }
    }
    func setEnabled(_ enabled: Bool) async throws {
        if enabled { try SMAppService.mainApp.register() }
        else { try await SMAppService.mainApp.unregister() }
    }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

@MainActor
final class MockLoginService: LoginService {
    var status: LoginStatus = .disabled
    var fail = false
    func setEnabled(_ enabled: Bool) async throws {
        if fail { throw CocoaError(.featureUnsupported) }
        status = enabled ? .pending : .disabled
    }
    func openSettings() { status = .enabled }
}

@MainActor @Observable
final class LoginModel {
    private let service: any LoginService
    private(set) var status: LoginStatus = .disabled
    private(set) var busy = false
    private(set) var failed = false

    init(_ service: any LoginService) { self.service = service }

    func reload() {
        guard !busy else { return }
        status = service.status
        failed = false
    }

    func openSettings() {
        service.openSettings()
        reload()
    }

    func apply(_ enabled: Bool) async {
        guard !busy else { return }
        let actual = service.status
        guard actual != .unavailable, enabled ? actual == .disabled : actual != .disabled else {
            reload()
            return
        }
        busy = true
        failed = false
        // The request may fail after the system has already reached the requested state.
        // Conversely, a successful return alone does not confirm a change.
        try? await service.setEnabled(enabled)
        status = service.status
        failed = enabled ? (status != .enabled && status != .pending) : status != .disabled
        busy = false
    }
}
