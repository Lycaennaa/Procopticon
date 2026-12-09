import Foundation
import XCTest
@testable import ProcopticonCore

/// How a process's values are measured between samples, and summed into a collapsed row's total.
final class ProcessMetricsTests: XCTestCase {
    private func taskStats(footprint: UInt64) -> TaskStats {
        let value = Int32(footprint / 10)
        let fields: [String: Any] = [
            "hasTaskInfo": true, "hasRusage": true,
            "virtualSize": footprint * 2, "residentSize": footprint,
            "userTimeNs": footprint * 3, "systemTimeNs": footprint * 2,
            "threadCount": value, "runningThreads": value, "priority": 31,
            "faults": value, "pageins": value, "cowFaults": value,
            "messagesSent": value, "messagesReceived": value,
            "syscallsMach": value, "syscallsUnix": value, "contextSwitches": value,
            "physFootprint": footprint, "lifetimeMaxFootprint": footprint + 50,
            "wiredSize": footprint, "diskBytesRead": footprint * 2,
            "diskBytesWritten": footprint * 3, "logicalWrites": footprint * 4,
            "instructions": footprint * 5, "cycles": footprint * 2,
            "energyNj": footprint * 4, "billedEnergy": footprint,
            "idleWakeups": footprint, "interruptWakeups": footprint,
            "runnableTimeNs": footprint, "neuralFootprint": footprint,
            "pcpuInstructions": footprint, "pcpuCycles": footprint, "pTimeNs": footprint,
            "compressed": footprint / 2, "purgeable": footprint / 4,
        ]
        let data = try! JSONSerialization.data(withJSONObject: fields)
        return try! JSONDecoder().decode(TaskStats.self, from: data)
    }

    private func record(_ pid: Int32, footprint: UInt64) -> ProcessRecord {
        var record = ProcessRecord(pid: pid, ppid: 1, pgid: pid, uid: 501, ruid: 501, rgid: 20, svuid: 501,
                                   status: 2, flags: 0, nice: 0, tty: 0, startMicros: Int64(pid), comm: "p\(pid)")
        record.stats = taskStats(footprint: footprint)
        record.fdCount = pid % 10
        return record
    }

    private func item(_ pid: Int32, cpu: Double, footprint: UInt64, readable: Bool = true, exited: Bool = false,
                      fdCount: Bool = true, machPorts: Bool = true, compressed: Bool = true,
                      history: [Double]? = nil, edit: (inout TaskStats) -> Void = { _ in }) -> ProcessItem {
        var record = record(pid, footprint: footprint)
        record.stats?.hasTaskInfo = readable
        record.stats?.hasRusage = readable
        if !compressed { record.stats?.compressed = nil }
        if !fdCount { record.fdCount = nil }
        if var stats = record.stats {
            edit(&stats)
            record.stats = stats
        }
        let network = NetworkCounters(bytesIn: footprint, bytesOut: footprint * 2, packetsIn: footprint / 10,
                                      packetsOut: footprint / 5)
        let state = ProcessState(record: record, time: 0, initial: true, network: network)
        state.cpu = cpu
        state.cpuUser = cpu / 2
        state.cpuKernel = cpu / 2
        state.diskReadRate = cpu * 10
        state.diskWriteRate = cpu * 20
        state.memoryDelta = Int64(cpu * 10)
        state.faultsDelta = Int64(cpu)
        state.gpu = cpu / 2
        state.netInRate = cpu * 3
        state.power = cpu / 4
        state.machPorts = machPorts ? Int(pid % 10) : nil
        var values = History(capacity: 3)
        for value in history ?? [cpu] { values.append(value) }
        state.cpuHistory = values
        state.powerHistory = values
        if exited { state.markRemoved() }
        return ProcessItem(state)
    }

    /// Links `parent` to `children` as `buildSnapshot` does for displayed processes.
    private func link(_ parent: ProcessItem, _ children: [ProcessItem]) {
        parent.children = children
        for child in children { child.parent = parent }
    }

    // MARK: Totals

    func testTotalSumsTheSubtreeWithoutChangingItsItems() {
        let parent = item(100, cpu: 1, footprint: 100)
        let child = item(101, cpu: 2, footprint: 200)
        let grandchild = item(102, cpu: 3, footprint: 300)
        link(parent, [child])
        link(child, [grandchild])

        ProcessAggregate.assignCollapsed(roots: [parent], collapsed: [child.key])

        let total = try! XCTUnwrap(child.subtreeAggregate)
        XCTAssertEqual(total.processCount, 2)
        XCTAssertFalse(total.isPartial)
        let m = total.metrics
        XCTAssertEqual(m.cpu, 5)
        XCTAssertEqual(m.cpuUser, 2.5)
        XCTAssertEqual(m.diskReadRate, 50)
        XCTAssertEqual(m.memoryDelta, 50)
        XCTAssertEqual(m.stats?.physFootprint, 500)
        XCTAssertEqual(m.stats?.totalTimeNs, 2_500)
        XCTAssertEqual(m.stats?.faults, 50)
        XCTAssertEqual(m.stats?.compressed, 250)
        XCTAssertEqual(m.network?.bytesIn, 500)
        XCTAssertEqual(m.network?.packetsOut, 100)
        XCTAssertEqual(m.fdCount, 3)
        XCTAssertEqual(m.machPorts, 3)
        XCTAssertEqual(m.cpuHistory.ordered, [5])

        XCTAssertEqual(child.shown.cpu, 5)
        XCTAssertEqual(child.cpu, 2)
        XCTAssertNil(parent.subtreeAggregate)
        XCTAssertEqual(parent.shown.cpu, 1)
        XCTAssertNil(grandchild.subtreeAggregate)
    }

    /// A collapsed row inside another isn't shown, so only the outer one gets a total.
    func testNestedCollapsedRowGetsNoTotal() {
        let parent = item(110, cpu: 1, footprint: 100)
        let child = item(111, cpu: 2, footprint: 200)
        let grandchild = item(112, cpu: 3, footprint: 300)
        link(parent, [child])
        link(child, [grandchild])

        ProcessAggregate.assignCollapsed(roots: [parent], collapsed: [parent.key, child.key])

        XCTAssertEqual(parent.subtreeAggregate?.metrics.cpu, 6)
        XCTAssertEqual(parent.subtreeAggregate?.processCount, 3)
        XCTAssertNil(child.subtreeAggregate)
    }

    /// The total is of the rows expanding would show: filtered-out processes aren't among the
    /// children, and a row whose children are all filtered out has nothing to collapse.
    func testTotalCoversOnlyDisplayedChildren() {
        let parent = item(120, cpu: 1, footprint: 100)
        let shown = item(121, cpu: 2, footprint: 200)
        let lonely = item(122, cpu: 4, footprint: 400)
        link(parent, [shown])

        ProcessAggregate.assignCollapsed(roots: [parent, lonely], collapsed: [parent.key, lonely.key])

        XCTAssertEqual(parent.subtreeAggregate?.metrics.cpu, 3)
        XCTAssertNil(lonely.subtreeAggregate)
    }

    /// An exited process uses nothing, though it stays listed for a moment with its last values;
    /// what still runs under it counts.
    func testExitedDescendantsAreLeftOut() {
        let parent = item(130, cpu: 1, footprint: 100)
        let exited = item(131, cpu: 50, footprint: 200, exited: true)
        let orphan = item(132, cpu: 3, footprint: 300)
        link(parent, [exited])
        link(exited, [orphan])

        ProcessAggregate.assignCollapsed(roots: [parent], collapsed: [parent.key])

        XCTAssertEqual(parent.subtreeAggregate?.metrics.cpu, 4)
        XCTAssertEqual(parent.subtreeAggregate?.processCount, 2)
    }

    /// A process that couldn't be read in full (another user's, without the helper) still has its
    /// known values summed, and marks the total as partial.
    func testUnreadableProcessMakesTheTotalPartial() {
        let parent = item(140, cpu: 4, footprint: 400)
        let other = item(141, cpu: 0, footprint: 0, readable: false)
        link(parent, [other])

        ProcessAggregate.assignCollapsed(roots: [parent], collapsed: [parent.key])

        let total = try! XCTUnwrap(parent.subtreeAggregate)
        XCTAssertTrue(total.isPartial)
        XCTAssertEqual(total.unreadableCount, 1)
        XCTAssertEqual(total.processCount, 2)
        XCTAssertEqual(total.metrics.cpu, 4)
        XCTAssertEqual(total.metrics.stats?.physFootprint, 400)
    }

    func testCountsAreSummedOverTheProcessesThatHaveThem() {
        let parent = item(150, cpu: 1, footprint: 100)
        let child = item(151, cpu: 2, footprint: 200, fdCount: false, machPorts: false, compressed: false)
        link(parent, [child])
        let alone = item(152, cpu: 1, footprint: 100, fdCount: false, machPorts: false, compressed: false)
        let aloneChild = item(153, cpu: 1, footprint: 100, fdCount: false, machPorts: false, compressed: false)
        link(alone, [aloneChild])

        ProcessAggregate.assignCollapsed(roots: [parent, alone], collapsed: [parent.key, alone.key])

        XCTAssertEqual(parent.subtreeAggregate?.metrics.fdCount, 0)
        XCTAssertEqual(parent.subtreeAggregate?.metrics.machPorts, 0)
        XCTAssertEqual(parent.subtreeAggregate?.metrics.stats?.compressed, 50)
        XCTAssertNil(alone.subtreeAggregate?.metrics.fdCount)
        XCTAssertNil(alone.subtreeAggregate?.metrics.machPorts)
        XCTAssertNil(alone.subtreeAggregate?.metrics.stats?.compressed)
    }

    /// Histories are summed newest with newest; a process seen for less time adds nothing earlier.
    func testHistoriesLineUpAtTheNewestSample() {
        let parent = item(160, cpu: 1, footprint: 100, history: [1, 2, 3])
        let child = item(161, cpu: 2, footprint: 200, history: [10])
        link(parent, [child])

        ProcessAggregate.assignCollapsed(roots: [parent], collapsed: [parent.key])

        XCTAssertEqual(parent.subtreeAggregate?.metrics.cpuHistory.ordered, [1, 2, 13])
    }

    func testSumsSaturateOnOverflow() {
        let big: UInt64 = 5_000_000_000_000_000_000
        func huge(_ stats: inout TaskStats) {
            stats.userTimeNs = big
            stats.systemTimeNs = big
            stats.idleWakeups = big
            stats.interruptWakeups = big
            stats.cycles = big * 3
        }
        let parent = item(170, cpu: 1, footprint: 100, edit: huge)
        let child = item(171, cpu: 2, footprint: 200, edit: huge)
        link(parent, [child])

        ProcessAggregate.assignCollapsed(roots: [parent], collapsed: [parent.key])

        let stats = parent.subtreeAggregate?.metrics.stats
        XCTAssertEqual(stats?.userTimeNs, big * 2)
        XCTAssertEqual(stats?.totalTimeNs, .max)
        XCTAssertEqual(stats?.wakeups, .max)
        XCTAssertEqual(stats?.cycles, .max)
    }

    func testDeepTreesAreWalkedWithoutRecursion() {
        let count = 5_000
        let items = (0..<count).map { item(Int32($0 + 1), cpu: 1, footprint: 1) }
        for (parent, child) in zip(items, items.dropFirst()) {
            link(parent, [child])
        }

        ProcessAggregate.assignCollapsed(roots: [items[0]], collapsed: [items[0].key])

        XCTAssertEqual(items[0].subtreeAggregate?.metrics.cpu, Double(count))
        XCTAssertNil(items[count - 1].subtreeAggregate)
    }

    // MARK: Sampling

    /// A process that becomes readable (as when the helper starts) has no lifetime's worth of CPU
    /// time land in one interval: deltas wait for two samples that both read their source.
    func testDeltasWaitForTwoReadableSamples() {
        let complete = record(180, footprint: 100)
        let state = ProcessState(record: complete, time: 1, initial: true)

        var unreadable = complete
        unreadable.stats?.hasTaskInfo = false
        unreadable.stats?.hasRusage = false
        state.update(record: unreadable, time: 2, cpuCount: 1, scaleToSystem: false)
        XCTAssertEqual(state.cpu, 0)

        state.update(record: complete, time: 3, cpuCount: 1, scaleToSystem: false)
        XCTAssertEqual(state.cpu, 0)
        XCTAssertEqual(state.diskReadRate, 0)

        var next = complete
        next.stats?.userTimeNs += 100_000_000
        next.stats?.systemTimeNs += 100_000_000
        next.stats?.faults += 7
        next.stats?.diskBytesRead += 500
        state.update(record: next, time: 4, cpuCount: 1, scaleToSystem: false)
        XCTAssertEqual(state.cpu, 20, accuracy: 0.01)
        XCTAssertEqual(state.faultsDelta, 7)
        XCTAssertEqual(state.diskReadRate, 500, accuracy: 0.01)
        XCTAssertEqual(state.cpuHistory.count, 3)
        XCTAssertEqual(state.cpuHistory.last, 20, accuracy: 0.01)
    }

    /// Without task info (an exited process, say), rusage still gives CPU time, memory and disk;
    /// only the Mach counters that come from task info stay at 0.
    func testRusageAloneStillMeasuresCPUAndDisk() {
        var first = record(181, footprint: 100)
        first.stats?.hasTaskInfo = false
        let state = ProcessState(record: first, time: 1, initial: true)

        var next = first
        next.stats?.userTimeNs += 50_000_000
        next.stats?.diskBytesWritten += 1_000
        next.stats?.faults += 7
        state.update(record: next, time: 2, cpuCount: 1, scaleToSystem: false)
        XCTAssertEqual(state.cpu, 5, accuracy: 0.01)
        XCTAssertEqual(state.diskWriteRate, 1_000, accuracy: 0.01)
        XCTAssertEqual(state.faultsDelta, 0)
    }
}
