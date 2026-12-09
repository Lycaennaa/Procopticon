import Foundation
import XCTest
@testable import Procopticon
@testable import ProcopticonCore

/// What each process-list column shows on a collapsed row with a total (*View ▸ Show Totals for
/// Collapsed Rows*). A column added later has to be classified here, so that one reading a
/// process's own value where the total belongs doesn't go unnoticed.
final class ProcessColumnTotalsTests: XCTestCase {
    /// Columns about the process itself rather than what it uses: a row shows its own, with a total
    /// or without.
    private let ownColumns: Set<String> = [
        "name", "pid", "user", "description", "title", "company", "version", "bundleId", "path", "downloadSource",
        "commandLine", "arch", "ppid", "responsible", "pgid", "tty", "realUser", "group", "state", "responding",
        "microphone", "camera", "screenRecording", "sandbox", "verification", "signer", "teamId", "hardened",
        "platform", "priority", "nice", "preventingSleep", "assertions", "memoryLimit", "jetsamPriority",
        "startTime", "runningTime",
    ]

    func testEveryColumnIsClassified() {
        for column in ProcessColumns.all() {
            let classes = [ProcessColumns.summed, ProcessColumns.notSummed, ownColumns].filter { $0.contains(column.id) }
            XCTAssertEqual(classes.count, 1, "\(column.id): add it to exactly one of ProcessColumns.summed, "
                           + "ProcessColumns.notSummed or this test's ownColumns")
        }
    }

    func testColumnsShowTheTotalWhereOneBelongs() throws {
        let parentState = state(1000, scale: 1)
        let withTotal = ProcessItem(parentState)
        let alone = ProcessItem(parentState)
        let child = ProcessItem(state(1001, scale: 2))
        withTotal.children = [child]
        child.parent = withTotal
        ProcessAggregate.assignCollapsed(roots: [withTotal], collapsed: [withTotal.key])
        XCTAssertNotNil(withTotal.subtreeAggregate)

        for column in ProcessColumns.all() {
            let id = column.id
            if ProcessColumns.summed.contains(id) {
                XCTAssertNotEqual(shown(column, withTotal), shown(column, alone), "\(id) doesn't show the total")
                if let export = column.exportValue {
                    XCTAssertNotEqual(export(withTotal), export(alone), "\(id) doesn't export the total")
                }
            } else if ProcessColumns.notSummed.contains(id) {
                XCTAssertEqual(column.text(withTotal), "", "\(id) shows a value beside a total")
                XCTAssertNotEqual(column.text(alone), "", "\(id) shows nothing without a total")
                XCTAssertEqual(column.exportValue?(withTotal), .null, "\(id) exports a value beside a total")
            } else if id != "runningTime" {
                XCTAssertEqual(shown(column, withTotal), shown(column, alone), "\(id) changes with a total")
            }
        }
    }

    func testTotalsAreMarked() {
        let parent = ProcessItem(state(1010, scale: 1))
        let unreadable = state(1011, scale: 2)
        unreadable.record.stats?.hasTaskInfo = false
        let child = ProcessItem(unreadable)
        parent.children = [child]
        let complete = ProcessItem(state(1012, scale: 1))
        let completeChild = ProcessItem(state(1013, scale: 2))
        complete.children = [completeChild]
        ProcessAggregate.assignCollapsed(roots: [parent, complete], collapsed: [parent.key, complete.key])

        let name = try! XCTUnwrap(ProcessColumns.all().first { $0.id == "name" })
        XCTAssertEqual(name.attributedText?(complete).string, "p1012  +1")
        XCTAssertEqual(name.attributedText?(completeChild).string, "p1013")
        XCTAssertEqual(name.text(complete), "p1012")

        let cpu = try! XCTUnwrap(ProcessColumns.all().first { $0.id == "cpu" })
        XCTAssertEqual(cpu.dimmed?(parent), true)
        XCTAssertEqual(cpu.dimmed?(complete), false)
        XCTAssertEqual(cpu.dimmed?(child), false)
        XCTAssertTrue(cpu.tooltip?(parent)?.contains("couldn't be read") == true)
        XCTAssertEqual(cpu.tooltip?(complete) ?? nil, "Total of this process and the 1 under it")
    }

    // MARK: Helpers

    private func shown(_ column: ProcessColumn, _ item: ProcessItem) -> String {
        column.kind == .graph ? "\(column.graph?(item)?.values ?? [])" : column.text(item)
    }

    /// A process with every value set, `scale` times a base, so that adding another changes each.
    private func state(_ pid: Int32, scale: UInt64) -> ProcessState {
        let base: UInt64 = 100_000_000 * scale
        let count = Int32(base / 10)
        let fields: [String: Any] = [
            "hasTaskInfo": true, "hasRusage": true,
            "virtualSize": base * 2, "residentSize": base, "userTimeNs": base * 30, "systemTimeNs": base * 20,
            "threadCount": count, "runningThreads": count, "priority": 31, "faults": count, "pageins": count,
            "cowFaults": count, "messagesSent": count, "messagesReceived": count, "syscallsMach": count,
            "syscallsUnix": count, "contextSwitches": count, "physFootprint": base, "lifetimeMaxFootprint": base * 2,
            "wiredSize": base, "diskBytesRead": base * 2, "diskBytesWritten": base * 3, "logicalWrites": base * 4,
            "instructions": base * 5, "cycles": base * 2, "energyNj": base * 40, "billedEnergy": base * 10,
            "idleWakeups": base, "interruptWakeups": base, "runnableTimeNs": base, "neuralFootprint": base,
            "pcpuInstructions": base, "pcpuCycles": base, "pTimeNs": base * 10, "compressed": base / 2,
            "purgeable": base / 4,
        ]
        var record = ProcessRecord(pid: pid, ppid: 1, pgid: pid, uid: 501, ruid: 501, rgid: 20, svuid: 501,
                                   status: 2, flags: 0, nice: 0, tty: 0, startMicros: 1_000_000, comm: "p\(pid)")
        record.stats = try! JSONDecoder().decode(TaskStats.self, from: JSONSerialization.data(withJSONObject: fields))
        record.fdCount = Int32(5 * scale)
        let d = Double(scale)
        let network = NetworkCounters(bytesIn: base, bytesOut: base * 2, packetsIn: base / 10, packetsOut: base / 5)
        let state = ProcessState(record: record, time: 0, initial: true, gpuTime: 5_000_000_000 * scale, network: network)
        state.cpu = 10 * d
        state.cpuUser = 6 * d
        state.cpuKernel = 4 * d
        state.diskReadRate = 1_000_000 * d
        state.diskWriteRate = 2_000_000 * d
        state.memoryDelta = Int64(10_000_000 * scale)
        state.faultsDelta = Int64(1_000 * scale)
        state.contextSwitchesDelta = Int64(1_000 * scale)
        state.syscallsDelta = Int64(1_000 * scale)
        state.wakeupsDelta = Int64(1_000 * scale)
        state.messagesDelta = Int64(1_000 * scale)
        // Instructions per cycle: 2 for the parent, 1 for the child, so the total's differs from both.
        state.cyclesDelta = 1_000_000
        state.instructionsDelta = 3_000_000 - 1_000_000 * scale
        state.power = 1 * d
        state.gpu = 5 * d
        state.netInRate = 1_000_000 * d
        state.netOutRate = 2_000_000 * d
        state.machPorts = Int(5 * scale)
        var history = History(capacity: 3)
        history.append(10 * d)
        state.cpuHistory = history
        state.memoryHistory = history
        state.ioHistory = history
        state.gpuHistory = history
        state.netHistory = history
        state.powerHistory = history
        return state
    }
}
