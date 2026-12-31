import XCTest
@testable import VirtCore

/// Nothing unsent is erased without asking (Dec 30, 2026; docs/unsent-2026-12.md).
final class UnsentTests: XCTestCase {
    let plain = "Plain words."

    // MARK: - The question and the answer

    func testTheQuestionToThePage() {
        XCTAssertEqual(UnsentAsk.script(id: "A1-b2", send: false),
                       "window.dispatchEvent(new CustomEvent('kinetic:unsent', { detail: { id: 'A1-b2', send: false } }));")
        XCTAssertTrue(UnsentAsk.script(id: "a", send: true)?.contains("send: true") == true)
        XCTAssertNotNil(UnsentAsk.script(id: UUID().uuidString, send: false))
        for bad in ["", "a'); alert(1); //", "a b", String(repeating: "a", count: 41)] { XCTAssertNil(UnsentAsk.script(id: bad, send: false), bad) }
        XCTAssertGreaterThan(UnsentAsk.sendSeconds, 20, "longer than the page's own limit for sending")
    }

    func testThePagesAnswer() {
        let all: [String: Any] = ["type": "unsent", "id": "a1", "workouts": 2, "refused": 1, "walks": 3, "drafts": 1, "plan": true, "notes": 4]
        let a = UnsentAsk.answer(object: all)
        XCTAssertEqual(a?.id, "a1")
        XCTAssertEqual(a?.unsent, Unsent(workouts: 2, refused: 1, walks: 3, drafts: 1, plan: true, notes: 4))
        XCTAssertEqual(UnsentAsk.answer(object: ["type": "unsent", "id": "a1", "workouts": 0])?.unsent, Unsent(), "left out is none")
        XCTAssertEqual(UnsentAsk.answer(object: ["type": "unsent", "id": "a1", "workouts": 1, "openWalks": 9, "more": "x"])?.unsent,
                       Unsent(workouts: 1), "more fields still read; Virt's own count never comes from the page")
    }

    /// Anything Virt can't read is "can't tell", never "nothing waiting".
    func testAnAnswerThatCantBeReadIsNoAnswer() {
        let bad: [[String: Any]] = [
            ["type": "unsent", "id": "a1"], ["type": "unsent", "workouts": 0], ["type": "unsent", "id": "a b", "workouts": 0],
            ["type": "unsent", "id": "a1", "workouts": -1], ["type": "unsent", "id": "a1", "workouts": 1e12],
            ["type": "unsent", "id": "a1", "workouts": "none"], ["type": "unsent", "id": "a1", "plan": "no"],
        ]
        for m in bad {
            XCTAssertNil(UnsentAsk.answer(object: m), "\(m)")
            XCTAssertTrue(UnsentAsk.isAnswer(object: m), "still never an Engine message")
        }
        XCTAssertNil(UnsentAsk.answer(object: ["type": "today", "id": "a1", "workouts": 0]))
        XCTAssertFalse(UnsentAsk.isAnswer(object: "unsent"))
        XCTAssertFalse(UnsentAsk.isAnswer(object: ["type": "signOut"]))
    }

    func testThePageSaysItAskedAlready() {
        XCTAssertTrue(UnsentAsk.checked(object: ["type": "signOut", "checked": true]))
        XCTAssertFalse(UnsentAsk.checked(object: ["type": "signOut"]), "an older page")
        XCTAssertFalse(UnsentAsk.checked(object: ["type": "signOut", "checked": false]))
        XCTAssertFalse(UnsentAsk.checked(object: ["type": "signOut", "checked": "true"]))
        XCTAssertEqual(AppRequest.decode(object: ["type": "signOut", "checked": true]), .signOut, "the same request as before")
        XCTAssertEqual(AppRequest.decode(object: ["type": "deleteAccount", "checked": true]), .deleteAccount)
    }

    // MARK: - What's counted

    func testCountsAndWords() {
        XCTAssertFalse(Unsent().any)
        XCTAssertEqual(Unsent(workouts: 1).words, "1 workout")
        XCTAssertEqual(Unsent(workouts: 1, refused: 1).words, "2 workouts")
        XCTAssertEqual(Unsent(workouts: 1, walks: 1).words, "1 workout and 1 walk")
        XCTAssertEqual(Unsent(workouts: 2, walks: 1, drafts: 1, plan: true, notes: 2, openWalks: 1).words,
                       "2 workouts, 1 unfinished workout, 1 walk, 1 unfinished walk, 1 plan change and 2 notes")
        for u in [Unsent(workouts: 1), Unsent(walks: 1), Unsent(plan: true), Unsent(notes: 1)] { XCTAssertTrue(u.any && u.canSend) }
        for u in [Unsent(refused: 1), Unsent(drafts: 1), Unsent(openWalks: 1)] { XCTAssertTrue(u.any && !u.canSend, "can't be sent, still said") }
    }

    /// Refused walks (tyleralocke #1127: `walks` counts every walk, `walksRefused` how many the server said no to):
    /// with nothing else waiting, no Try again that can't work. A page that doesn't say is as before.
    func testOnlyRefusedWalksOffersNoTryAgain() {
        func ask(_ more: [String: Any]) -> LeaveWarning? {
            let m = ["type": "unsent", "id": "a1"].merging(more) { $1 } as [String: Any]
            guard let u = UnsentAsk.answer(object: m)?.unsent else { return nil }
            return LeaveWarning.ask(.signOut, left: u, asked: true, plain: plain)
        }
        let refused = ask(["walks": 2, "walksRefused": 2])
        XCTAssertEqual(refused?.message, "2 walks haven't been saved to your account yet, and signing out erases them from this phone.", "counted once")
        XCTAssertEqual(refused?.again, false)
        XCTAssertEqual(refused?.stay, "Stay signed in")
        XCTAssertEqual(ask(["walks": 2, "walksRefused": 2, "refused": 1, "drafts": 1])?.again, false, "none of it can be sent")
        XCTAssertEqual(ask(["walks": 2, "walksRefused": 1])?.again, true, "one can")
        XCTAssertEqual(ask(["walks": 2, "walksRefused": 2, "workouts": 1])?.again, true)
        XCTAssertEqual(ask(["walks": 2])?.again, true, "an older page")
        XCTAssertEqual(ask(["walks": 1, "walksRefused": 9])?.message, ask(["walks": 1, "walksRefused": 1])?.message)
        XCTAssertNil(ask(["walks": 1, "walksRefused": -1]), "can't be read: can't tell")
        XCTAssertNil(UnsentAsk.answer(object: ["type": "unsent", "id": "a1", "walksRefused": 0]), "not a count of its own")
    }

    /// A finished walk waiting for Save or Discard is waiting work too, and can't be sent by trying again.
    func testAWalkWaitingForItsAnswerCounts() {
        let w = LeaveWarning.ask(.signOut, left: Unsent(heldWalks: 1), asked: true, plain: plain)
        XCTAssertEqual(w?.message, "1 walk hasn't been saved to your account yet, and signing out erases it from this phone.")
        XCTAssertEqual(w?.again, false)
        XCTAssertEqual(Unsent(walks: 1, heldWalks: 1).words, "2 walks")
        XCTAssertEqual(KeptWork.leaving(.ranOut, left: Unsent(heldWalks: 1)), .ranOutKeeping)
    }

    // MARK: - Signing out

    func testSigningOutWithSomethingWaitingWarns() {
        for asked in [true, false] {
            let w = LeaveWarning.ask(.signOut, left: Unsent(workouts: 2), asked: asked, plain: plain)
            XCTAssertEqual(w, LeaveWarning(title: "Not saved yet",
                message: "2 workouts haven't been saved to your account yet, and signing out erases them from this phone.",
                leave: "Sign out anyway", stay: "Cancel", again: true))
        }
        let one = LeaveWarning.ask(.signOut, left: Unsent(drafts: 1), asked: true, plain: plain)
        XCTAssertEqual(one?.message, "1 unfinished workout hasn't been saved to your account yet, and signing out erases it from this phone.")
        XCTAssertEqual(one?.stay, "Stay signed in")
        XCTAssertEqual(one?.again, false, "nothing that can be sent")
    }

    func testAPageThatCantAnswerIsSaidPlainlyAndLeftToThePerson() {
        for asked in [true, false] {
            let w = LeaveWarning.ask(.signOut, left: nil, asked: asked, plain: plain)
            XCTAssertEqual(w?.message, "Virt can't check whether everything on this phone is saved to your account. Signing out erases anything that isn't.")
            XCTAssertEqual(w?.leave, "Sign out anyway")
            XCTAssertEqual(w?.stay, "Stay signed in")
        }
    }

    func testWithNothingWaitingItsTheOneOrdinaryQuestion() {
        XCTAssertNil(LeaveWarning.ask(.signOut, left: Unsent(), asked: true, plain: plain), "the page asked: no second question")
        XCTAssertEqual(LeaveWarning.ask(.signOut, left: Unsent(), asked: false, plain: plain),
                       LeaveWarning(title: "Sign out of Virt?", message: plain, leave: "Sign out", stay: "Cancel", again: false))
    }

    func testTryAgainSaysWhatHappened() {
        let before = Unsent(workouts: 2, walks: 1)
        func said(_ answer: Unsent?) -> LeaveWarning? {
            let a = LeaveWarning.after(before: before, answer: answer)
            return LeaveWarning.ask(.signOut, left: a.left, asked: true, tried: a.tried, plain: plain)
        }
        let all = said(Unsent())
        XCTAssertEqual(all?.message, "Everything is saved to your account now. Plain words.")
        XCTAssertEqual(all?.leave, "Sign out")
        XCTAssertEqual(said(Unsent(walks: 1))?.message, "2 saved. 1 walk hasn't been saved to your account yet, and signing out erases it from this phone.")
        XCTAssertTrue(said(before)?.message.hasPrefix("That didn't go through. 2 workouts and 1 walk haven't") == true)
        XCTAssertTrue(said(nil)?.message.hasPrefix("Virt didn't hear back in time. 2 workouts and 1 walk haven't") == true, "no answer is never read as all sent")
        XCTAssertEqual(said(before)?.again, true)
    }

    // MARK: - Delete account: warned the same way, never held up

    func testDeleteAccountWarnsAndIsNeverHeldUp() {
        XCTAssertNil(LeaveWarning.ask(.delete, left: Unsent(), asked: true, plain: plain))
        XCTAssertEqual(LeaveWarning.ask(.delete, left: Unsent(), asked: false, plain: plain)?.message, plain)
        let waiting = LeaveWarning.ask(.delete, left: Unsent(workouts: 2), asked: true, plain: plain)
        XCTAssertEqual(waiting?.message, "Plain words. 2 workouts haven't been saved to your account yet, and deleting it erases those from this phone too.")
        let unknown = LeaveWarning.ask(.delete, left: nil, asked: true, plain: plain)
        XCTAssertTrue(unknown?.message.contains("Virt can't check") == true)
        for w in [waiting, unknown] {
            XCTAssertEqual(w?.title, "Delete your account?")
            XCTAssertEqual(w?.leave, "Delete", "always there")
            XCTAssertEqual(w?.again, false)
        }
    }

    // MARK: - A sign-in that ran out

    func testASignInThatRanOutKeepsWhatIsntSaved() {
        XCTAssertEqual(KeptWork.leaving(.ranOut, left: Unsent(workouts: 1)), .ranOutKeeping)
        XCTAssertEqual(KeptWork.leaving(.ranOut, left: nil), .ranOutKeeping, "can't tell: kept")
        XCTAssertEqual(KeptWork.leaving(.ranOut, left: Unsent()), .ranOut, "nothing waiting: as before")
        XCTAssertEqual(KeptWork.leaving(.signInAgain, left: nil), .signInAgain)
        XCTAssertTrue(KeptWork.notes(.ranOutKeeping, left: nil))
        XCTAssertTrue(KeptWork.notes(.signInAgain, left: Unsent(walks: 1)))
        XCTAssertFalse(KeptWork.notes(.signInAgain, left: Unsent()))
        XCTAssertFalse(KeptWork.notes(.signOut, left: nil))

        let k = AccountPlan.Leave.ranOutKeeping
        XCTAssertTrue(k.keepsPageData)
        XCTAssertFalse(k.asksSamePerson)
        XCTAssertTrue(k.clearsFasting, "everything else goes, as when a session runs out")
        XCTAssertTrue(LinkPlan.forgetsHeld(after: k))
        XCTAssertTrue(PushPlan.deletesToken(after: k))
        XCTAssertFalse(k.signsOutOnServer)
        XCTAssertEqual(k.note, "Your sign-in ran out. Sign in again to save what's still on this phone.")
        for l in [AccountPlan.Leave.signOut, .deleted, .ranOut] { XCTAssertFalse(l.keepsPageData, "\(l)") }
    }

    private func virt(_ c: String, id: String?) -> FriendSession {
        FriendSession(token: "Vacct" + String(repeating: c, count: 64), name: "Sam", accountMark: id.flatMap { RouteOwner.idMark($0, path: "virt") })
    }

    func testOnlyASurelyDifferentPersonIsAsked() {
        let kept = KeptWork(sessions: [virt("a", id: "one")])
        XCTAssertFalse(kept.isSomeoneElse(virt("b", id: "one")), "the same account, a new session")
        XCTAssertTrue(kept.isSomeoneElse(virt("b", id: "two")))
        XCTAssertFalse(kept.isSomeoneElse(virt("b", id: nil)), "can't tell: the page compares the server's ids")
        XCTAssertFalse(KeptWork(sessions: [virt("a", id: nil)]).isSomeoneElse(virt("b", id: "two")), "its account was never known")
        XCTAssertFalse(KeptWork(sessions: []).isSomeoneElse(virt("b", id: "two")))

        let owner = FriendSession(token: "ownersession0123456789", name: "Tyler", owner: true)
        XCTAssertTrue(kept.isSomeoneElse(owner))
        XCTAssertTrue(KeptWork(sessions: [owner]).isSomeoneElse(virt("b", id: "two")))
        XCTAssertFalse(KeptWork(sessions: [owner]).isSomeoneElse(owner))

        // an old-path account's mark can't be compared with a Virt account's: the same person may be behind both
        let old = FriendSession(token: "oldpathsession0123456789", name: "Sam", accountMark: RouteOwner.idMark("9", path: "players"))
        XCTAssertFalse(KeptWork(sessions: [old]).isSomeoneElse(virt("b", id: "two")))
        var swapped = virt("a", id: nil)
        swapped.accountMark = old.accountMark
        XCTAssertFalse(KeptWork(sessions: [swapped, old]).isSomeoneElse(virt("b", id: "two")))
    }

    func testWhatsKeptHoldsNoSessionOrName() throws {
        let s = virt("a", id: "one")
        let kept = KeptWork(sessions: [s])
        let data = try XCTUnwrap(kept.encoded())
        XCTAssertEqual(KeptWork.decode(data), kept)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(s.token) || text.contains("Sam"), "marks only")
        XCTAssertNil(KeptWork.decode(Data("no".utf8)))
        XCTAssertNotNil(KeptWork.decode(Data(#"{"marks":[]}"#.utf8)), "optional fields may be missing")
    }

    // MARK: - The app's side (read from the source)

    private func source(_ path: String) -> String? {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testEveryNativeWayOutAsksFirst() throws {
        let shell = try XCTUnwrap(source("App/ShellController.swift"), "the app's sources aren't next to the package")
        let settings = try XCTUnwrap(source("App/SettingsView.swift"))
        XCTAssertTrue(settings.contains(#"Button("Sign out") { ask(.signOut) { account.leave() } }"#))
        XCTAssertTrue(settings.contains(#"Button("Delete account", role: .destructive) { ask(.delete) { runDelete() } }"#))
        XCTAssertTrue(shell.contains("guard !checked else { return leaveDoor() }"), "the page's own signOut: only one that looked goes straight on")
        XCTAssertTrue(shell.contains("if !go { go = await self.mayLeave(.delete, asked: true) }"))
        for l in ["leaveDoor(why: .ranOut)", "leaveDoor(why: .signInAgain)", "leaveDoor(why: .signInToDelete)"] {
            XCTAssertFalse(shell.contains(l), "\(l): only through signInRanOut")
        }
        XCTAssertTrue(shell.contains("if !why.keepsPageData { KeptMemory.forget() }"))
    }
}
