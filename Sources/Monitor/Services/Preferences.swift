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
    case disabled, enabled, pending, notFound, unavailable

    init(_ status: SMAppService.Status) {
        switch status {
        case .notRegistered: self = .disabled
        case .enabled: self = .enabled
        case .requiresApproval: self = .pending
        case .notFound: self = .notFound
        @unknown default: self = .unavailable
        }
    }
}

@MainActor
protocol LoginService {
    var status: LoginStatus { get }
    func setEnabled(_ enabled: Bool) async throws
    func openSettings()
}

struct MacLoginService: LoginService {
    var status: LoginStatus { LoginStatus(SMAppService.mainApp.status) }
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
    private(set) var failureMessage: String?
    var failed: Bool { failureMessage != nil }

    init(_ service: any LoginService) { self.service = service }

    func reload() {
        guard !busy else { return }
        status = service.status
        failureMessage = nil
    }

    func openSettings() {
        service.openSettings()
        reload()
    }

    func apply(_ enabled: Bool) async {
        guard !busy else { return }
        let actual = service.status
        // A missing service does not establish that login is off. Only the
        // explicit enable action may ask macOS to register it.
        switch (actual, enabled) {
        case (.disabled, true), (.notFound, true), (.pending, false), (.enabled, false):
            break
        default:
            status = actual
            failureMessage = nil
            return
        }
        busy = true
        defer { busy = false }
        failureMessage = nil
        // The request may fail after the system has already reached the requested state.
        // Conversely, a successful return alone does not confirm a change.
        var errorCode: Int?
        do { try await service.setEnabled(enabled) }
        catch { errorCode = (error as NSError).code }
        status = service.status
        let confirmed = enabled ? (status == .enabled || status == .pending) : status == .disabled
        if !confirmed {
            failureMessage = errorCode.map { "更改失败（错误 \($0)）" } ?? "系统尚未确认更改"
        }
    }
}
