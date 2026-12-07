import Testing
@testable import NozzleCastShared

struct ArchiveCoverMatcherTests {
    private let archives = [
        ArchiveCoverCandidate(id: 9, name: "bracket_v2.gcode", hasThumbnail: true),
        ArchiveCoverCandidate(id: 8, name: "benchy.gcode", hasThumbnail: false),
        ArchiveCoverCandidate(id: 7, name: "benchy.gcode", hasThumbnail: true),
    ]

    @Test func aRunningJobMatchesItsOwnFileIgnoringSuffixAndPath() {
        #expect(ArchiveCoverMatcher.pick(archives, jobName: "bracket_v2") == 9)
        #expect(ArchiveCoverMatcher.pick(archives, jobName: "prints/Bracket_V2.gcode") == 9)
        #expect(ArchiveCoverMatcher.pick(archives, jobName: "benchy.gcode.3mf") == 7)
    }

    @Test func aRunningJobWithNoMatchingArchiveGetsNoCover() {
        #expect(ArchiveCoverMatcher.pick(archives, jobName: "something_else") == nil)
    }

    @Test func anIdlePrinterGetsItsLastPrintThatHasAThumbnail() {
        #expect(ArchiveCoverMatcher.pick(archives, jobName: nil) == 9)
        #expect(ArchiveCoverMatcher.pick(archives, jobName: "  ") == 9)
        #expect(ArchiveCoverMatcher.pick([], jobName: nil) == nil)
        #expect(ArchiveCoverMatcher.pick([ArchiveCoverCandidate(id: 1, name: "x", hasThumbnail: false)], jobName: nil) == nil)
    }
}
