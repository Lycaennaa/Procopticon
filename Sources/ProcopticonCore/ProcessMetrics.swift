import Foundation

/// The values of a process that add up across processes. A collapsed row in the process list can
/// show them summed over the process and its displayed descendants (see `ProcessAggregate`), so
/// the list reads them from `ProcessItem.shown`.
public struct ProcessMetrics: Sendable {
    /// Task statistics. In a total, the counters and sizes are sums; values that belong to one
    /// process (priority, peak footprint, virtual size) mean nothing there.
    public var stats: TaskStats?
    public var cpu: Double
    public var cpuUser: Double
    public var cpuKernel: Double
    public var diskReadRate: Double
    public var diskWriteRate: Double
    public var memoryDelta: Int64
    public var faultsDelta: Int64
    public var pageinsDelta: Int64
    public var contextSwitchesDelta: Int64
    public var syscallsDelta: Int64
    public var wakeupsDelta: Int64
    public var cyclesDelta: UInt64
    public var instructionsDelta: UInt64
    public var messagesDelta: Int64
    public var power: Double
    /// GPU usage (percent of the GPU's time) over the last interval.
    public var gpu: Double
    /// GPU time used by the process's GPU connections while Procopticon watched, plus what they had
    /// used when first seen.
    public var gpuTimeNs: UInt64
    /// Network traffic of the process's sockets (nil if it has had none while watched); see
    /// `ProcessState.updateNetwork`.
    public var network: NetworkCounters?
    public var netInRate: Double
    public var netOutRate: Double
    public var cpuHistory: History
    public var memoryHistory: History
    public var ioHistory: History
    public var gpuHistory: History
    /// Receive + send rate.
    public var netHistory: History
    /// Estimated power draw, in watts.
    public var powerHistory: History
    /// Mach port names held, when counted (see `ProcessStore.wantsPortCounts`).
    public var machPorts: Int?
    /// Open file descriptors, when they could be counted.
    public var fdCount: Int32?

    public var ioTotalRate: Double { diskReadRate + diskWriteRate }
    public var netTotalRate: Double { netInRate + netOutRate }
}

extension ProcessMetrics {
    init(_ s: ProcessState) {
        self.init(stats: s.record.stats, cpu: s.cpu, cpuUser: s.cpuUser, cpuKernel: s.cpuKernel,
                  diskReadRate: s.diskReadRate, diskWriteRate: s.diskWriteRate, memoryDelta: s.memoryDelta,
                  faultsDelta: s.faultsDelta, pageinsDelta: s.pageinsDelta, contextSwitchesDelta: s.contextSwitchesDelta,
                  syscallsDelta: s.syscallsDelta, wakeupsDelta: s.wakeupsDelta, cyclesDelta: s.cyclesDelta,
                  instructionsDelta: s.instructionsDelta, messagesDelta: s.messagesDelta, power: s.power, gpu: s.gpu,
                  gpuTimeNs: s.gpuTimeNs, network: s.network, netInRate: s.netInRate, netOutRate: s.netOutRate,
                  cpuHistory: s.cpuHistory, memoryHistory: s.memoryHistory, ioHistory: s.ioHistory,
                  gpuHistory: s.gpuHistory, netHistory: s.netHistory, powerHistory: s.powerHistory,
                  machPorts: s.machPorts, fdCount: s.record.fdCount)
    }
}
