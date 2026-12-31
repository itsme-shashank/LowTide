import Foundation

/// How full the disk is.
nonisolated struct DiskSpace: Equatable, Sendable, Codable {
    var capacity: Int64
    /// Space nothing is using right now.
    var free: Int64
    /// What Finder calls available: free space plus what macOS clears by itself when it's needed.
    var available: Int64
    /// Used by everything outside the system volumes.
    var dataUsed: Int64

    /// The number that matches Finder and System Settings.
    var used: Int64 { capacity - available }
    /// Everything that takes up room, including what macOS could clear by itself.
    var occupied: Int64 { capacity - free }
    /// So full that there may not even be room to write down what goes where.
    var isFull: Bool { free < 100_000_000 }
    /// macOS itself: its sealed volume, startup files and swap.
    var systemUsed: Int64 { max(0, occupied - dataUsed) }

    static func read(volume: String = "/System/Volumes/Data") -> DiskSpace? {
        var info = statfs()
        guard statfs(volume, &info) == 0 else { return nil }
        let block = Int64(info.f_bsize)
        let capacity = Int64(info.f_blocks) * block
        let free = Int64(info.f_bavail) * block
        let values = try? URL(fileURLWithPath: volume).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let available = values?.volumeAvailableCapacityForImportantUsage ?? free
        return DiskSpace(
            capacity: capacity, free: free,
            available: min(capacity, max(free, available)),
            dataUsed: spaceUsed(by: volume) ?? capacity - free
        )
    }

    /// One volume's own use. All the volumes on a disk share its free space, so this can't be worked out from that.
    private static func spaceUsed(by volume: String) -> Int64? {
        struct Answer { var length: UInt32 = 0; var low: UInt32 = 0; var high: UInt32 = 0 }
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.volattr = ATTR_VOL_INFO | attrgroup_t(ATTR_VOL_SPACEUSED)
        var answer = Answer()
        guard getattrlist(volume, &request, &answer, MemoryLayout<Answer>.size, 0) == 0, answer.length >= 12 else { return nil }
        return Int64(answer.high) << 32 | Int64(answer.low)
    }
}
