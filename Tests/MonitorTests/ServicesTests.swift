import AppKit
import Foundation
import ServiceManagement
import Testing
@testable import Monitor

@Test func loginSystemStatusMapping() {
    #expect(LoginStatus(.notRegistered) == .disabled)
    #expect(LoginStatus(.notFound) == .notFound)
    #expect(LoginStatus(.enabled) == .enabled)
    #expect(LoginStatus(.requiresApproval) == .pending)
}

@MainActor @Test func missingLoginItemNeedsExplicitRequestAndConfirmation() async {
    final class Service: LoginService {
        var status = LoginStatus.notFound
        var next = LoginStatus.notFound
        var changes: [Bool] = []
        var fail = false
        func setEnabled(_ enabled: Bool) async throws {
            changes.append(enabled)
            status = next
            if fail { throw NSError(domain: "TestLogin", code: 42) }
        }
        func openSettings() {}
    }
    let service = Service()
    let model = LoginModel(service)
    model.reload()
    model.openSettings()
    await model.apply(false)
    #expect(service.changes.isEmpty)
    #expect(model.status == .notFound)
    await model.apply(true)
    #expect(model.status == .notFound && model.failed && !model.busy)
    service.fail = true
    await model.apply(true)
    #expect(model.failureMessage?.contains("42") == true)
    service.next = .enabled
    await model.apply(true)
    #expect(model.status == .enabled && !model.failed)
    await model.apply(true)
    #expect(service.changes == [true, true, true])
    service.status = .disabled
    model.reload()
    #expect(model.status == .disabled && service.changes.count == 3)
}

@MainActor @Test func loginStateTransitions() async {
    let mock = MockLoginService()
    let model = LoginModel(mock)
    model.reload()
    #expect(model.status == .disabled)
    await model.apply(true)
    #expect(model.status == .pending)
    await model.apply(false)
    #expect(model.status == .disabled)
    await model.apply(true)
    model.openSettings()
    #expect(model.status == .enabled)
    mock.status = .disabled
    model.reload()
    #expect(model.status == .disabled)
    mock.fail = true
    await model.apply(true)
    #expect(model.failed && !model.busy)
    #expect(model.status == .disabled)
    mock.status = .unavailable
    await model.apply(true)
    #expect(model.status == .unavailable)
}

@MainActor @Test func preferencesRoundTrip() throws {
    let suite = "MonitorTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let prefs = Preferences(defaults: defaults)
    func volume(_ id: String) -> Volume {
        Volume(id: id, path: "/Volumes/test", name: "test", capacity: 100, available: 60)
    }
    #expect(prefs.interval == 1)
    #expect(prefs.theme == .system)
    prefs.show(volume("uuid:A"), false)
    prefs.show(volume("mount:1"), false)
    #expect(!prefs.shows(volume("mount:1")))
    prefs.discardUnmounted([])
    #expect(prefs.shows(volume("mount:1")))
    prefs.interval = 5
    prefs.theme = .dark
    let next = Preferences(defaults: defaults)
    #expect(!next.shows(volume("uuid:A")))
    #expect(next.shows(volume("uuid:B")))
    #expect(next.interval == 5 && next.theme == .dark)
}

@MainActor @Test func previewDoesNotUseLiveMetrics() {
    let model = MonitorStore(preview: true)
    model.start()
    #expect(model.history.current == 0.12)
    #expect(model.visibleVolumes.count == 2)
    for volume in model.volumes { model.preferences.show(volume, false) }
    #expect(model.visibleVolumes.isEmpty)
    model.stop()
}

@MainActor @Test func loginReloadNeverWritesToSystem() async {
    final class Spy: LoginService {
        var status = LoginStatus.enabled
        var changes: [Bool] = []
        var settingsOpened = false
        func setEnabled(_ enabled: Bool) async throws { changes.append(enabled) }
        func openSettings() { settingsOpened = true }
    }
    let service = Spy()
    let store = MonitorStore(preview: true, loginService: service)
    store.start()
    store.login.reload()
    #expect(store.login.status == .enabled)
    for status in [LoginStatus.pending, .disabled, .notFound, .unavailable] {
        service.status = status
        store.login.reload()
        #expect(store.login.status == status)
    }
    store.login.openSettings()
    #expect(service.settingsOpened)
    #expect(store.login.status == .unavailable)
    await store.login.apply(true)
    store.stop()
    #expect(service.changes.isEmpty)
    service.status = .disabled
    store.login.reload()
    await store.login.apply(true)
    #expect(service.changes == [true])
    #expect(store.login.status == .disabled)
}

@Test func exclusiveInstanceUntilRelease() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("instance.lock")
    do {
        let first = try #require(try InstanceLock(at: path))
        let second = try withExtendedLifetime(first) { try InstanceLock(at: path) }
        #expect(second == nil)
    }
    _ = try #require(try InstanceLock(at: path))
}

@MainActor @Test func remountDistinguishesIdentityFromNameAndPath() {
    let store = MonitorStore(preview: true)
    func disk(_ id: String, _ name: String) -> Volume {
        Volume(id: id, path: "/Volumes/" + name, name: name, capacity: 100, available: 20)
    }
    let original = disk("uuid:one", "Backup")
    let temporary = disk("mount:two", "Portable")
    store.acceptVolumes([original, temporary])
    store.preferences.show(original, false)
    store.preferences.show(temporary, false)
    store.acceptVolumes(nil)
    #expect(store.visibleVolumes.isEmpty)
    store.acceptVolumes([])
    let renamed = disk(original.id, "Renamed")
    let replacement = disk("uuid:three", original.name)
    store.acceptVolumes([renamed, replacement, temporary])
    #expect(store.visibleVolumes == [replacement, temporary])
    #expect(!store.preferences.shows(renamed))
}

@MainActor @Test func restoreIgnoresStaleMountsAndInvalidPreferences() throws {
    let suite = "MonitorTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Volume(id: "mount:7:/Volumes/Backup", path: "/Volumes/Backup",
                         name: "Backup", capacity: 100, available: 20)
    let known = Volume(id: "uuid:stable", path: "/Volumes/Renamed",
                       name: "Renamed", capacity: 100, available: 20)
    defaults.set(-1, forKey: "interval")
    defaults.set("unknown", forKey: "theme")
    defaults.set([known.id, session.id], forKey: "hiddenVolumes")
    let restored = Preferences(defaults: defaults)
    #expect(restored.interval == 1)
    #expect(restored.theme == .system)
    #expect(restored.shows(session))
    #expect(!restored.shows(known))
    restored.show(session, false)
    #expect(!restored.shows(session))
    #expect(Preferences(defaults: defaults).shows(session))
}

@MainActor @Test func loginFailureReadsBackSystemStatusAndAllowsRetry() async {
    final class Service: LoginService {
        var status: LoginStatus = .disabled
        var changes: [Bool] = []
        func setEnabled(_ enabled: Bool) async throws {
            changes.append(enabled)
            if changes.count == 1 {
                status = .unavailable
                throw CocoaError(.featureUnsupported)
            }
            status = enabled ? .pending : .disabled
        }
        func openSettings() {}
    }
    let service = Service()
    let model = LoginModel(service)
    await model.apply(true)
    #expect(model.failed && !model.busy)
    #expect(model.status == .unavailable)
    await model.apply(true)
    #expect(service.changes == [true])
    service.status = .disabled
    model.reload()
    #expect(!model.failed)
    await model.apply(true)
    #expect(model.status == .pending)
    await model.apply(true)
    #expect(service.changes == [true, true])
    await model.apply(false)
    #expect(model.status == .disabled)
    #expect(service.changes == [true, true, false])
}

@MainActor @Test func immediateUnmountPreservesOtherDisksAndForgetsTemporaryChoice() {
    let store = MonitorStore(loginService: MockLoginService())
    let a = Volume(id: "mount:7:/Volumes/Backup", path: "/Volumes/Backup", name: "Backup", capacity: 100, available: 20)
    let b = Volume(id: "mount:8:/Volumes/Backup 1", path: "/Volumes/Backup 1", name: "Backup", capacity: 100, available: 70)
    store.acceptVolumes([a, b])
    store.preferences.show(a, false)
    store.preferences.show(b, false)
    store.refreshVolumes(unmountedPath: a.path)
    #expect(store.volumes == [b])
    #expect(!store.preferences.shows(b))
    store.acceptVolumes([a, b])
    #expect(store.visibleVolumes == [a])
}

@MainActor @Test func unmountEventRequiresConfirmedLocalPath() throws {
    let path = "/Volumes/照片 2026"
    let url = URL(fileURLWithPath: path, isDirectory: true)
    let info = [NSWorkspace.volumeURLUserInfoKey: url]
    for name in [NSWorkspace.didMountNotification, NSWorkspace.willUnmountNotification,
                 NSWorkspace.didRenameVolumeNotification] {
        #expect(AppDelegate.unmountedPath(from: Notification(name: name, userInfo: info)) == nil)
    }
    let unmount = NSWorkspace.didUnmountNotification
    #expect(AppDelegate.unmountedPath(from: Notification(name: unmount, userInfo: info)) == path)
    #expect(AppDelegate.unmountedPath(from: Notification(name: unmount)) == nil)
    let remote = try #require(URL(string: "https://example.invalid/Volumes/Archive"))
    let event = Notification(name: unmount, userInfo: [NSWorkspace.volumeURLUserInfoKey: remote])
    #expect(AppDelegate.unmountedPath(from: event) == nil)
}

@MainActor @Test func loginOutcomeFollowsSystemReadback() async {
    final class Service: LoginService {
        var status: LoginStatus = .disabled
        var next: LoginStatus = .disabled
        var throwsAfterChange = false
        var changes: [Bool] = []
        func setEnabled(_ enabled: Bool) async throws {
            changes.append(enabled)
            status = next
            if throwsAfterChange { throw CocoaError(.featureUnsupported) }
        }
        func openSettings() {}
    }
    let service = Service()
    let model = LoginModel(service)
    await model.apply(true)
    #expect(model.status == .disabled && model.failed)
    service.next = .pending
    await model.apply(true)
    #expect(model.status == .pending && !model.failed)
    await model.apply(false)
    #expect(model.status == .pending && model.failed)
    service.next = .disabled
    service.throwsAfterChange = true
    await model.apply(false)
    #expect(model.status == .disabled && !model.failed)
    service.next = .enabled
    await model.apply(true)
    #expect(model.status == .enabled && !model.failed)
    #expect(!model.busy)
    #expect(service.changes == [true, true, false, false, true])
}

@MainActor @Test func loginIgnoresRepeatedActionsDuringAnOutstandingRequest() async {
    final class Service: LoginService {
        var status: LoginStatus = .enabled
        var changes: [Bool] = []
        var duringChange: (() async -> Void)?
        func setEnabled(_ enabled: Bool) async throws {
            changes.append(enabled)
            if changes.count == 1 { await duringChange?() }
            status = enabled ? .enabled : .disabled
        }
        func openSettings() {}
    }
    let service = Service()
    let model = LoginModel(service)
    model.reload()
    service.duringChange = { [weak model] in
        guard let model else { return }
        #expect(model.busy)
        model.reload()
        await model.apply(false)
        #expect(model.busy)
    }
    await model.apply(false)
    #expect(service.changes == [false])
    #expect(!model.busy && !model.failed)
    #expect(model.status == .disabled)
}
