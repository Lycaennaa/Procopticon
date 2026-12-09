import Foundation

/// What a collapsed row shows with *View ▸ Roll Up Child Stats When Collapsed*: the metrics of the
/// process and of the descendants it would show expanded, summed.
public struct ProcessAggregate: Sendable {
    public let metrics: ProcessMetrics
    /// The processes summed: the collapsed one and its displayed descendants that are still running.
    public let processCount: Int
    /// How many of those couldn't be read in full (without the helper, other users' processes), so
    /// that the total leaves out part of what they use.
    public let unreadableCount: Int
    public var isPartial: Bool { unreadableCount > 0 }

    init(summing items: [ProcessItem]) {
        processCount = items.count
        unreadableCount = items.count(where: { item in
            guard let stats = item.stats else { return true }
            return !(stats.hasTaskInfo && stats.hasRusage)
        })
        let all = items.map(\.metrics)
        var stats: TaskStats?
        for value in all.compactMap(\.stats) {
            if stats == nil {
                stats = value
            } else {
                stats?.add(value)
            }
        }
        var network: NetworkCounters?
        for value in all.compactMap(\.network) {
            var total = network ?? NetworkCounters()
            total.bytesIn = Self.add(total.bytesIn, value.bytesIn)
            total.bytesOut = Self.add(total.bytesOut, value.bytesOut)
            total.packetsIn = Self.add(total.packetsIn, value.packetsIn)
            total.packetsOut = Self.add(total.packetsOut, value.packetsOut)
            network = total
        }
        func sum(_ value: (ProcessMetrics) -> Double) -> Double { all.reduce(0) { $0 + value($1) } }
        func sum(_ value: (ProcessMetrics) -> Int64) -> Int64 { all.reduce(0) { Self.add($0, value($1)) } }
        func sum(_ value: (ProcessMetrics) -> UInt64) -> UInt64 { all.reduce(0) { Self.add($0, value($1)) } }
        func history(_ value: (ProcessMetrics) -> History) -> History { Self.sumHistory(all.map(value)) }
        let ports = all.compactMap(\.machPorts)
        let fds = all.compactMap(\.fdCount)
        metrics = ProcessMetrics(
            stats: stats, cpu: sum(\.cpu), cpuUser: sum(\.cpuUser), cpuKernel: sum(\.cpuKernel),
            diskReadRate: sum(\.diskReadRate), diskWriteRate: sum(\.diskWriteRate), memoryDelta: sum(\.memoryDelta),
            faultsDelta: sum(\.faultsDelta), pageinsDelta: sum(\.pageinsDelta),
            contextSwitchesDelta: sum(\.contextSwitchesDelta), syscallsDelta: sum(\.syscallsDelta),
            wakeupsDelta: sum(\.wakeupsDelta), cyclesDelta: sum(\.cyclesDelta), instructionsDelta: sum(\.instructionsDelta),
            messagesDelta: sum(\.messagesDelta), power: sum(\.power), gpu: sum(\.gpu), gpuTimeNs: sum(\.gpuTimeNs),
            network: network, netInRate: sum(\.netInRate), netOutRate: sum(\.netOutRate),
            cpuHistory: history(\.cpuHistory), memoryHistory: history(\.memoryHistory), ioHistory: history(\.ioHistory),
            gpuHistory: history(\.gpuHistory), netHistory: history(\.netHistory), powerHistory: history(\.powerHistory),
            machPorts: ports.isEmpty ? nil : ports.reduce(0) { Int(clamping: Int64($0) + Int64($1)) },
            fdCount: fds.isEmpty ? nil : fds.reduce(0) { Int32(clamping: Int64($0) + Int64($1)) })
    }

    /// Gives each collapsed row with displayed children the total of its subtree, as the list
    /// shows it: filtered, and without processes that have exited. Call once `children` is set.
    /// A collapsed row inside another is hidden, so it gets none.
    static func assignCollapsed(roots: [ProcessItem], collapsed: Set<ProcessKey>) {
        guard !collapsed.isEmpty else { return }
        var pending = roots
        while let item = pending.popLast() {
            guard collapsed.contains(item.key), !item.children.isEmpty else {
                pending.append(contentsOf: item.children)
                continue
            }
            var subtree = [item]
            var descendants = item.children
            while let descendant = descendants.popLast() {
                if !descendant.isRemoved { subtree.append(descendant) }
                descendants.append(contentsOf: descendant.children)
            }
            item.subtreeAggregate = ProcessAggregate(summing: subtree)
        }
    }

    // Sums saturate: counters of many processes, or values read from them, can overflow.

    private static func add(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? (rhs >= 0 ? .max : .min) : sum
    }

    private static func add(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
    }

    /// Sums histories sample by sample, newest with newest; a process seen for less time adds
    /// nothing to the samples from before it was seen.
    private static func sumHistory(_ histories: [History]) -> History {
        let samples = histories.map(\.ordered)
        let count = samples.map(\.count).max() ?? 0
        var result = History(capacity: histories.map(\.capacity).max() ?? 120)
        for offset in 0..<count {
            var value = 0.0
            for history in samples {
                let index = offset - (count - history.count)
                if index >= 0 { value += history[index] }
            }
            result.append(value)
        }
        return result
    }
}

private extension TaskStats {
    mutating func add(_ other: TaskStats) {
        func sum(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
            let (value, overflow) = lhs.addingReportingOverflow(rhs)
            return overflow ? .max : value
        }
        func sum(_ lhs: Int32, _ rhs: Int32) -> Int32 {
            Int32(clamping: Int64(lhs) + Int64(rhs))
        }
        hasTaskInfo = hasTaskInfo && other.hasTaskInfo
        hasRusage = hasRusage && other.hasRusage
        virtualSize = sum(virtualSize, other.virtualSize)
        residentSize = sum(residentSize, other.residentSize)
        userTimeNs = sum(userTimeNs, other.userTimeNs)
        systemTimeNs = sum(systemTimeNs, other.systemTimeNs)
        threadCount = sum(threadCount, other.threadCount)
        runningThreads = sum(runningThreads, other.runningThreads)
        faults = sum(faults, other.faults)
        pageins = sum(pageins, other.pageins)
        cowFaults = sum(cowFaults, other.cowFaults)
        messagesSent = sum(messagesSent, other.messagesSent)
        messagesReceived = sum(messagesReceived, other.messagesReceived)
        syscallsMach = sum(syscallsMach, other.syscallsMach)
        syscallsUnix = sum(syscallsUnix, other.syscallsUnix)
        contextSwitches = sum(contextSwitches, other.contextSwitches)
        physFootprint = sum(physFootprint, other.physFootprint)
        lifetimeMaxFootprint = sum(lifetimeMaxFootprint, other.lifetimeMaxFootprint)
        wiredSize = sum(wiredSize, other.wiredSize)
        diskBytesRead = sum(diskBytesRead, other.diskBytesRead)
        diskBytesWritten = sum(diskBytesWritten, other.diskBytesWritten)
        logicalWrites = sum(logicalWrites, other.logicalWrites)
        instructions = sum(instructions, other.instructions)
        cycles = sum(cycles, other.cycles)
        energyNj = sum(energyNj, other.energyNj)
        billedEnergy = sum(billedEnergy, other.billedEnergy)
        idleWakeups = sum(idleWakeups, other.idleWakeups)
        interruptWakeups = sum(interruptWakeups, other.interruptWakeups)
        runnableTimeNs = sum(runnableTimeNs, other.runnableTimeNs)
        neuralFootprint = sum(neuralFootprint, other.neuralFootprint)
        pcpuInstructions = sum(pcpuInstructions, other.pcpuInstructions)
        pcpuCycles = sum(pcpuCycles, other.pcpuCycles)
        pTimeNs = sum(pTimeNs, other.pTimeNs)
        if let value = other.compressed { compressed = sum(compressed ?? 0, value) }
        if let value = other.purgeable { purgeable = sum(purgeable ?? 0, value) }
    }
}
