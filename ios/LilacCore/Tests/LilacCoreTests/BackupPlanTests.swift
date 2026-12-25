import Foundation
import Testing
@testable import LilacCore

@Suite struct BackupPlanTests {
    let start = DayKey(year: 2026, month: 3, day: 4)

    @Test func eachCadenceIsDueOnItsDay() {
        for (cadence, days) in [(BackupCadence.daily, 1), (.weekly, 7), (.monthly, 30)] {
            #expect(!cadence.isDue(last: start, today: start.adding(days - 1)))
            #expect(cadence.isDue(last: start, today: start.adding(days)))
            #expect(cadence.isDue(last: nil, today: start))
        }
        #expect(!BackupCadence.off.isDue(last: nil, today: start))
        #expect(!BackupCadence.off.isDue(last: start, today: start.adding(400), moved: true))
    }

    @Test func aWrongClockDoesNotStopBackups() {
        #expect(BackupCadence.weekly.isDue(last: start.adding(300), today: start))
        #expect(!BackupCadence.weekly.isDue(last: start.adding(1), today: start))
    }

    @Test func aSaferPlaceIsUsedTheNextDay() {
        #expect(!BackupCadence.monthly.isDue(last: start, today: start, moved: true))
        #expect(BackupCadence.monthly.isDue(last: start, today: start.adding(1), moved: true))
    }

    @Test func lateIsThreeDaysPastDue() {
        for (cadence, days) in [(BackupCadence.daily, 1), (.weekly, 7), (.monthly, 30)] {
            #expect(!cadence.isLate(last: start, since: start, today: start.adding(days + 3)))
            #expect(cadence.isLate(last: start, since: start, today: start.adding(days + 4)))
        }
        #expect(!BackupCadence.off.isLate(last: nil, since: start, today: start.adding(400)))
    }

    @Test func latenessCountsFromTheStartOfTheSchedule() {
        #expect(!BackupCadence.weekly.isLate(last: nil, since: start, today: start.adding(10)))
        #expect(BackupCadence.weekly.isLate(last: nil, since: start, today: start.adding(11)))
        // Monthly changed to daily: the old backup is 20 days old, but the new schedule began today.
        #expect(!BackupCadence.daily.isLate(last: start.adding(-20), since: start, today: start))
    }

    @Test func aSecondKeyIsNeverMadeSilently() {
        #expect(BackupKeyAction.decide(hasKey: true, existing: nil) == .useSaved)
        #expect(BackupKeyAction.decide(hasKey: true, existing: 3) == .useSaved)
        #expect(BackupKeyAction.decide(hasKey: false, existing: 0) == .makeNew)
        #expect(BackupKeyAction.decide(hasKey: false, existing: 1) == .askForKey)
        #expect(BackupKeyAction.decide(hasKey: false, existing: nil) == .wait)
        #expect(BackupKeyAction.decide(hasKey: nil, existing: 0) == .wait)
        #expect(BackupKeyAction.decide(hasKey: false, existing: 1, allowNew: true) == .makeNew)
        // An unreadable keychain may well hold a key, whatever the person tapped.
        #expect(BackupKeyAction.decide(hasKey: nil, existing: 0, allowNew: true) == .wait)
    }

    @Test func namesAreReadBack() throws {
        let name = BackupFile.name(for: start, phone: "A1B2")
        let entry = try #require(BackupEntry(name: name))
        #expect(entry.phone == "A1B2" && entry.day == start && entry.name == name)
        #expect(BackupEntry(name: ".\(name).icloud") == entry)
        #expect(BackupEntry(name: "Lilac A1B2 2026-03-04 2.lilacbackup")?.day == start)
        for odd in ["holiday.jpg", "Lilac.lilacbackup", "Lilac A1B2 someday.lilacbackup", "Other A1B2 2026-03-04.lilacbackup", ""] {
            #expect(BackupEntry(name: odd) == nil)
        }
        #expect(BackupFile.isBackup(".\(name).icloud") && !BackupFile.isBackup("holiday.jpg"))
    }

    @Test func listsPutTheNewestFirst() {
        let names = [(0, "A1"), (2, "B2"), (2, "A1"), (1, "B2")].map { BackupFile.name(for: start.adding($0.0), phone: $0.1) }
        let entries = names.compactMap(BackupEntry.init)
        #expect(BackupEntry.newestFirst(entries, phone: "A1").map(\.name) == [names[2], names[1], names[3], names[0]])
        #expect(BackupEntry.newestOfEachPhone(entries).map(\.name).sorted() == [names[1], names[2]].sorted())
    }

    @Test func pruningLeavesTheOtherPhoneAlone() {
        let mine = (0..<20).map { BackupFile.name(for: start.adding($0 * 7), phone: "A1") }
        let theirs = (0..<20).map { BackupFile.name(for: start.adding($0 * 7), phone: "B2") }
        // One of mine isn't downloaded, and shows up twice while iCloud catches up.
        let folder = (mine + theirs + [".\(mine[0]).icloud", "holiday.jpg"]).shuffled()
        #expect(BackupFile.toPrune(folder, phone: "A1", days: 40, most: 40) == Array(mine.prefix(6)))
        #expect(BackupFile.toPrune(folder, phone: "B2", days: 40, most: 0) == Array(theirs.prefix(6)))
    }

    @Test func aNearlyEmptyPhonePrunesNothing() {
        let mine = (0..<20).map { BackupFile.name(for: start.adding($0), phone: "A1") }
        #expect(BackupFile.toPrune(mine, phone: "A1", days: 3, most: 40).isEmpty)
    }
}
