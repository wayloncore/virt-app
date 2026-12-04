import XCTest
@testable import VirtCore

/// The zero sound with the phone locked and no notification (Tyler, Nov 27): when the sound keeper runs, which zeros
/// it plays and when, and that no timer notification is left waiting.
final class SoundKeeperTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_795_021_200)
    func s(_ n: TimeInterval) -> Date { t0.addingTimeInterval(n) }

    func resting(_ len: TimeInterval = 90) -> TimerBoard {
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Legs A"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "rest:0", kind: .rest, label: "Rest", endsAt: s(len), startedAt: s(0), next: "set 2 of Plank")), now: s(0))
        return b
    }

    func testRunsOnlyDuringAWorkoutWithVirtAwayAndSoundsOn() {
        let b = resting()
        XCTAssertTrue(SoundKeeper.shouldRun(soundsOn: true, away: true, board: b, live: true, now: s(5)))
        XCTAssertTrue(SoundKeeper.shouldRun(soundsOn: true, away: true, board: b, live: false, now: s(5)),
                      "a running countdown is enough, whatever the page last said")
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: false, away: true, board: b, live: true, now: s(5)), "Sounds off: no keeper")
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: false, board: b, live: true, now: s(5)),
                       "Virt on the screen plays its own sounds, as before")
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: true, board: TimerBoard(), live: false, now: s(5)), "no workout")
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: true, board: TimerBoard(), live: true, now: s(5)),
                       "the page's word alone, with nothing on the board, isn't a workout")
    }

    func testBetweenSetsAndPausedItKeepsGoingWhileTheWorkoutIsLive() {
        var b = resting()
        b.apply(.pause, now: s(10))
        XCTAssertTrue(b.alerts(now: s(11)).isEmpty)
        XCTAssertTrue(SoundKeeper.shouldRun(soundsOn: true, away: true, board: b, live: true, now: s(11)), "paused mid-workout")
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: true, board: b, live: false, now: s(11 + SoundKeeper.margin)),
                       "the page said the workout's over")
        // the rest ended; between sets, so a Log set from the lock screen starts a rest that sounds
        var c = resting(30)
        c.apply(.timerEnd(id: "rest:0"), now: s(30))
        XCTAssertTrue(SoundKeeper.shouldRun(soundsOn: true, away: true, board: c, live: true, now: s(60)))
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: true, board: c, live: true, now: s(30 + TimerBoard.quietLimit + 1)),
                       "quiet past the limit: stops, never outside a workout")
        XCTAssertEqual(SoundKeeper.nextCheck(board: c, now: s(60)), s(30 + TimerBoard.quietLimit), "the app looks again when it lapses")
        c.apply(.workoutClose, now: s(70))
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: true, board: c, live: false, now: s(71)), "workout over")
    }

    /// Dec 2026 (audit H3): a zero far ahead never keeps the loop going by itself. A 2 h 50 min rest with no sign of the
    /// workout for 45 minutes: off, until its zero comes within reach.
    func testAFarZeroNeverKeepsTheLoopGoingAlone() {
        let len: TimeInterval = Limits.maxAhead - 600
        let far = resting(len)
        XCTAssertTrue(SoundKeeper.shouldRun(soundsOn: true, away: true, board: far, live: true, now: s(60)), "just started: a fresh sign")
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: true, board: far, live: true, now: s(TimerBoard.quietLimit + 1)),
                       "quiet for 45 minutes, the zero still far: off (build 111 kept going)")
        XCTAssertEqual(SoundKeeper.nextCheck(board: far, now: s(TimerBoard.quietLimit + 1)), s(len - TimerBoard.quietLimit))
        XCTAssertTrue(SoundKeeper.shouldRun(soundsOn: true, away: true, board: far, live: true, now: s(len - 60)), "within reach again")
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Legs A"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "rest:far", kind: .rest, label: "Rest", endsAt: s(Limits.maxAhead + 1), startedAt: s(0), next: "")), now: s(0))
        XCTAssertNil(b.countdown, "an end past Limits.maxAhead is refused")
    }

    /// The page asleep at the zero, nothing following, and the page's own word that the workout's over: on only for
    /// the margin, so the zero sound rings out.
    func testTheMarginAfterTheLastZero() {
        let d = resting(30)
        XCTAssertTrue(SoundKeeper.shouldRun(soundsOn: true, away: true, board: d, live: false, now: s(31)))
        XCTAssertFalse(SoundKeeper.shouldRun(soundsOn: true, away: true, board: d, live: false, now: s(30 + SoundKeeper.margin + 1)))
    }

    func testCuesStartEarlyByTheirLeadIn() {
        let b = resting()
        let chime = SoundKeeper.cues(board: b, style: .chime, now: s(5))
        XCTAssertEqual(chime.count, 1)
        XCTAssertEqual(chime[0].cue, .go)
        XCTAssertEqual(chime[0].file, SoundStyle.startFile)
        XCTAssertEqual(chime[0].zeroAt, s(90))
        XCTAssertEqual(chime[0].playAt, s(87), "the green light's count-in starts 3 s early (Nov 27)")
        XCTAssertNil(chime[0].tick, "the green light is its own count-in")
        XCTAssertEqual(chime[0].beats, 3)
        XCTAssertEqual(chime[0].key, "virt.timer.rest:0@\(s(90).timeIntervalSince1970)")
        let classic = SoundKeeper.cues(board: b, style: .classic, now: s(5))
        XCTAssertEqual(classic[0].playAt, s(87), "Classic counts in with Chime's tick, its chime on the zero")
        XCTAssertEqual(classic[0].file, "virt-chime.wav")
        XCTAssertEqual(classic[0].tick, "virt-chime-tick.caf")
        // inside the count-in: from the next beat that fits; with under a second, just the zero sound, on time
        let late = SoundKeeper.cues(board: b, style: .chime, now: s(88.5))
        XCTAssertEqual(late.map(\.beats), [1])
        XCTAssertEqual(late.map(\.playAt), [s(89)])
        let last = SoundKeeper.cues(board: b, style: .chime, now: s(89.5))
        XCTAssertEqual(last.map(\.beats), [0])
        XCTAssertEqual(last.map(\.playAt), [s(90)])
        XCTAssertTrue(SoundKeeper.cues(board: b, style: .chime, now: s(91)).isEmpty)
    }

    /// Classic (one chime for both zeros) through the keeper: the 3-2-1 with Chime's tick before each zero.
    func testClassicThroughTheKeeper() {
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Intervals"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "int:0", kind: .work, label: "Work", endsAt: s(30), startedAt: s(0), next: "Rest", upcoming: [
            Step(id: "int:1", kind: .intervalRest, label: "Rest", endsAt: s(45)),
        ])), now: s(0))
        let cues = SoundKeeper.cues(board: b, style: .classic, now: s(1))
        XCTAssertEqual(cues.map(\.cue), [.rest, .go])
        XCTAssertEqual(cues.map(\.file), ["virt-chime.wav", "virt-chime.wav"])
        XCTAssertEqual(cues.map(\.playAt), [s(27), s(42)], "the 3-2-1 ticks before each zero, locked too (Nov 27)")
        XCTAssertEqual(cues.map(\.tick), ["virt-chime-tick.caf", "virt-chime-tick.caf"])
        // Digital: its own tick and its own, louder tick gain
        let d = SoundKeeper.cues(board: b, style: .digital, now: s(1))
        XCTAssertEqual(d.first?.file, "virt-digital-rest.caf")
        XCTAssertEqual(d.first?.tick, "virt-digital-tick.caf")
        XCTAssertEqual(d.first?.tickVolume, SoundStyle.digital.tickVolume)
        XCTAssertEqual(d.map(\.playAt), [s(27), s(42)])
    }

    func testEveryUpcomingZeroIsAhead() {
        var b = TimerBoard()
        b.apply(.workoutStart(title: "Intervals"), now: s(0))
        b.apply(.timerStart(TimerStart(id: "int:0", kind: .work, label: "Work", endsAt: s(30), startedAt: s(0), next: "Rest", upcoming: [
            Step(id: "int:1", kind: .intervalRest, label: "Rest", endsAt: s(45)),
            Step(id: "int:2", kind: .work, label: "Work", endsAt: s(75)),
        ])), now: s(0))
        let cues = SoundKeeper.cues(board: b, style: .digital, now: s(1))
        XCTAssertEqual(cues.map(\.zeroAt), [s(30), s(45), s(75)])
        XCTAssertEqual(cues.map(\.cue), [.rest, .go, .rest])
        XCTAssertEqual(cues[1].playAt, s(45 - SoundStyle.startLead))
        XCTAssertEqual(cues.map(\.playAt), [s(27), s(42), s(72)])
        // pause: nothing ahead; skip forward to the next step: its zeros only
        var p = b
        p.apply(.pause, now: s(10))
        XCTAssertTrue(SoundKeeper.cues(board: p, style: .digital, now: s(10)).isEmpty)
    }

    func testNoTimerNotificationIsLeftWaiting() {
        let pending = ["virt.timer.rest:0", "virt.reminder.2026-11-28", "virt.timer.int:1", "something-else"]
        XCTAssertEqual(TimerAlerts.pendingToRemove(pending), ["virt.timer.rest:0", "virt.timer.int:1"], "reminders stay")
        XCTAssertTrue(SoundKeeper.State.on.covers)
        XCTAssertFalse(SoundKeeper.State.interrupted.covers)
        XCTAssertFalse(SoundKeeper.State.failed.covers)
    }

    /// The pieces the app needs for it, read from the source (a Mac build is what proves they compile).
    func testTheAppHoldsAMixablePlaybackSessionOnlyForTheKeeper() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let keeper = try String(contentsOf: root.appendingPathComponent("App/BackgroundSound.swift"), encoding: .utf8)
        XCTAssertTrue(keeper.contains("setCategory(.playback, mode: .default, options: [.mixWithOthers])"), "his music keeps playing")
        XCTAssertFalse(keeper.contains(".duckOthers"), "no ducking while locked")
        XCTAssertTrue(keeper.contains("setCategory(.ambient, options: [.mixWithOthers])"), "handed back as ambient")
        XCTAssertTrue(keeper.contains("interruptionNotification") && keeper.contains("routeChangeNotification"))
        let spec = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(spec.contains("UIBackgroundModes: [audio, location]"), "audio for the keeper, location for walks (Dec 2026)")
        let engine = try String(contentsOf: root.appendingPathComponent("App/Engine.swift"), encoding: .utf8)
        XCTAssertFalse(engine.contains("UNMutableNotificationContent"), "a timer zero never schedules a notification (Tyler, Nov 27)")
        XCTAssertFalse(engine.contains("requestAuthorization"), "a workout never asks for notification permission")
        let reminders = try String(contentsOf: root.appendingPathComponent("App/Reminders.swift"), encoding: .utf8)
        XCTAssertTrue(reminders.contains("requestAuthorization"), "only turning on the reminders asks")
        XCTAssertTrue(engine.contains("BackgroundSound.shared.covers(key)"), "the app's own chime never doubles the keeper's")
        XCTAssertTrue(engine.contains("BackgroundSound.shared.appStarted(key)"), "nor the keeper the app's")
        XCTAssertTrue(keeper.contains("CountInSound.player(for: c)"), "the keeper plays the count-in and the zero as one sound")
        XCTAssertTrue(keeper.contains("play(atTime:"), "scheduled ahead on the audio clock")
    }
}
