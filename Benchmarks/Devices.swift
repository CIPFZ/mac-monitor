import Foundation

// Only the isolated benchmark uses these gates. Never block the main actor.
@main @MainActor
enum Devices {
    static var accepted: [String] = []
    static var ticks = 0
    static var reads = 0
    static var advance = false
    private nonisolated static let gate = DispatchSemaphore(value: 0)

    static func waitForTick() async {
        ticks += 1
        while !advance && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        advance = false
    }

    nonisolated static func read() -> [Volume]? {
        let number = DispatchQueue.main.sync {
            reads += 1
            return reads
        }
        precondition(gate.wait(timeout: .now() + 10) == .success)
        return [Volume(id: "uuid:demo", path: "/Volumes/Demo", name: "v\(number)", capacity: 100, available: 60)]
    }

    static func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw CocoaError(.userCancelled) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    static func main() async throws {
        let store = MonitorStore(loginService: MockLoginService())
        print("scenario,passed")
        var passed = true
        func check(_ name: String, _ ok: Bool) {
            print("\(name),\(ok)")
            passed = passed && ok
        }
        store.start()
        store.start()
        try await wait { reads == 1 && ticks == 1 && store.history.time > 0 }
        check("initial_baseline", store.history.current == nil)
        for target in 2...4 {
            advance = true
            try await wait { ticks == target }
        }
        gate.signal()
        try await wait { !accepted.isEmpty || reads > 1 }
        check("slow_read_survives_three_ticks", accepted == ["v1"] && reads == 1)
        // An explicit change must still invalidate the in-flight snapshot.
        store.refreshVolumes()
        try await wait { reads == 2 }
        for _ in 0..<20 { store.refreshVolumes() }
        gate.signal()
        try await wait { reads == 3 }
        gate.signal()
        try await wait { accepted.last == "v3" }
        check("mount_burst", !accepted.contains("v2") && reads == 3)
        try await wait { store.history.current != nil }
        store.refreshVolumes()
        try await wait { reads == 4 }
        store.stop()
        store.stop()
        check("sleep_reset", store.history.points.isEmpty && store.history.time == 0 && store.memory == nil)
        store.start()
        store.start()
        try await wait { ticks == 5 && store.history.time > 0 }
        check("wake_baseline", store.history.current == nil && store.history.points.isEmpty)
        gate.signal()
        try await wait { reads == 5 }
        gate.signal()
        try await wait { accepted.last == "v5" }
        check("discard_pre_sleep_read", !accepted.contains("v4") && store.volumes.first?.name == "v5")
        try await wait { store.history.current != nil }
        check("wake_sampling", store.history.points.count == 1 && reads == 5 && ticks == 5)
        store.stop()
        print("# complete")
        if !passed { exit(1) }
    }
}
