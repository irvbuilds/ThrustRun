import Testing
@testable import ThrustRunCore

/// The play area is 800 points tall; the bottom half starts at y = 400.
private func bottomTouch() -> TouchTracker { TouchTracker(startY: 600, height: 800) }
private func topTouch() -> TouchTracker { TouchTracker(startY: 200, height: 800) }

@Suite("Hold to boost vs. swipe")
struct TouchTrackerTests {
    @Test func defaultHoldDelayIs120Milliseconds() {
        #expect(TouchTracker.Tuning().holdDelay == 0.12)
    }

    @Test func stillHoldInBottomHalfStartsBoostAfterTheDelay() {
        var touch = bottomTouch()
        touch.advance(by: 0.1)
        #expect(!touch.isBoosting)
        touch.advance(by: 0.03)
        #expect(touch.isBoosting)
    }

    @Test func smallDriftStillCountsAsHolding() {
        var touch = bottomTouch()
        #expect(touch.move(dx: 6, dy: -5) == .none)
        touch.advance(by: 0.2)
        #expect(touch.isBoosting)
    }

    @Test func topHalfNeverBoosts() {
        var touch = topTouch()
        touch.advance(by: 2)
        #expect(!touch.isBoosting)
        #expect(touch.move(dx: -60, dy: 0) == .dashLeft)
    }

    @Test func movingBeforeTheDelayIsASwipeNotABoost() {
        var touch = bottomTouch()
        touch.advance(by: 0.05)
        #expect(touch.move(dx: 12, dy: 0) == .none)
        touch.advance(by: 1)
        #expect(!touch.isBoosting)
        #expect(touch.move(dx: 45, dy: 0) == .dashRight)
    }

    @Test func aSwipeFiresOnceWhenItCrossesTheThreshold() {
        var touch = bottomTouch()
        #expect(touch.move(dx: -40, dy: 2) == .dashLeft)
        #expect(touch.move(dx: -90, dy: 2) == .none)
        #expect(touch.end(dx: -120, dy: 2) == .none)
    }

    @Test func upwardSwipeJumps() {
        var touch = bottomTouch()
        #expect(touch.move(dx: 3, dy: -50) == .jump)
    }

    @Test func swipeThatEndsBeforeCrossingIsResolvedOnLift() {
        var touch = bottomTouch()
        #expect(touch.move(dx: 0, dy: -20) == .none)
        #expect(touch.end(dx: 0, dy: -35) == .jump)
    }

    @Test func quickTapDoesNothing() {
        var touch = bottomTouch()
        touch.advance(by: 0.05)
        #expect(touch.end(dx: 1, dy: 1) == .none)
        #expect(!touch.isBoosting)
    }

    @Test func swipingWhileBoostingDashesAndKeepsBoosting() {
        var touch = bottomTouch()
        touch.advance(by: 0.15)
        #expect(touch.isBoosting)
        #expect(touch.move(dx: 40, dy: 0) == .dashRight)
        #expect(touch.isBoosting)
        #expect(touch.move(dx: 50, dy: 0) == .none, "the next dash needs another full swipe")
        #expect(touch.move(dx: 5, dy: 0) == .dashLeft)
    }

    @Test func liftingEndsTheBoostWithoutASwipe() {
        var touch = bottomTouch()
        touch.advance(by: 0.2)
        #expect(touch.end(dx: 4, dy: 4) == .none)
        #expect(!touch.isBoosting)
    }

    @Test func boostStartsWithinTwoTenthsOfASecond() {
        #expect(TouchTracker.Tuning().holdDelay <= 0.2)
        var touch = bottomTouch()
        var elapsed = 0.0
        while !touch.isBoosting, elapsed < 0.5 {
            touch.advance(by: 1.0 / 60)
            elapsed += 1.0 / 60
        }
        #expect(touch.isBoosting)
        #expect(elapsed <= 0.2 + 1e-9, "boost started after \(elapsed) s")
    }

    @Test func quickSwipeStillDashesWithoutBoosting() {
        var touch = bottomTouch()
        // A swipe that travels past the threshold within ~0.1 s dashes and never turns into a boost.
        touch.advance(by: 0.05)
        #expect(touch.move(dx: -36, dy: 4) == .dashLeft)
        for _ in 0..<12 { touch.advance(by: 1.0 / 60) }
        #expect(!touch.isBoosting)
        #expect(touch.end(dx: -60, dy: 4) == .none)
        #expect(!touch.isBoosting)
    }

    @Test func holdDelayIsTunable() {
        var tuning = TouchTracker.Tuning()
        tuning.holdDelay = 0.3
        var touch = TouchTracker(startY: 600, height: 800, tuning: tuning)
        touch.advance(by: 0.2)
        #expect(!touch.isBoosting)
        touch.advance(by: 0.11)
        #expect(touch.isBoosting)
    }
}
