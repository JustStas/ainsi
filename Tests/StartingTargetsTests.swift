import XCTest
@testable import Ainsi

@MainActor final class StartingTargetsTests: XCTestCase {
    private let today = "2026-12-18"
    private var draft: StartingTargetsDraft {
        StartingTargetsDraft(age: "30", height: "180", weight: "77", sex: .male, activity: .light)
    }

    private func withDiary(_ test: (Diary, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("diary.json")
        try test(Diary(url: url), url)
    }

    func testSetupChecklistOnlyChecksConfirmedConnections() {
        typealias Status = OnboardingChoice.State
        XCTAssertEqual(Status.chatGPT(connected: false, signingIn: false), .pending)
        XCTAssertEqual(Status.chatGPT(connected: false, signingIn: true), .working)
        XCTAssertEqual(Status.chatGPT(connected: true, signingIn: false), .done)
        XCTAssertEqual(Status.appleHealth(.disconnected), .pending)
        XCTAssertEqual(Status.appleHealth(.connected), .done)
        XCTAssertEqual(Status.appleHealth(.syncing), .working)
        for state in [HealthConnectionStatus.chooseSource, .checkAccess, .checkSync] {
            XCTAssertEqual(Status.appleHealth(state), .attention)
        }
        XCTAssertEqual(Status.iCloud(.checking, syncing: false), .working)
        XCTAssertEqual(Status.iCloud(.synced, syncing: true), .working)
        XCTAssertEqual(Status.iCloud(.synced, syncing: false), .done)
        XCTAssertEqual(Status.iCloud(.empty, syncing: false), .done)
        for state in [CloudSync.Status.accountChanged, .signedOut, .retrying] {
            XCTAssertEqual(Status.iCloud(state, syncing: false), .attention)
        }
    }

    func testEstimateRequiresExplicitProfileAndAdultInputs() {
        var value = StartingTargetsDraft(age: "30", height: "180", weight: "77")
        XCTAssertNil(value.calculatedPlan)
        value.sex = .male
        XCTAssertNil(value.calculatedPlan)
        value.activity = .light
        XCTAssertEqual(value.profile?.resting, 1750)
        XCTAssertEqual(value.calculatedPlan?.targets.calories, 2800)
        value.age = "17"
        XCTAssertNil(value.calculatedPlan)
        XCTAssertNotNil(value.profileIssue)
        value.age = "30"
        value.height = "99"
        XCTAssertNil(value.calculatedPlan)
        value.height = "180,0"
        value.weight = "77,5"
        XCTAssertEqual(value.calculatedPlan?.goal, 77.5)
        value.weight = "nan"
        XCTAssertNil(value.calculatedPlan)
        value.weight = "350"
        XCTAssertNil(value.calculatedPlan)
        XCTAssertNotNil(value.profileIssue)
    }

    func testNoInventedGoalOrImpossiblePace() throws {
        var value = draft
        value.direction = .lose
        XCTAssertNil(value.calculatedPlan)
        value.goalWeight = "79"
        XCTAssertNil(value.calculatedPlan)
        XCTAssertNotNil(value.goalIssue)
        value.goalWeight = "75"
        XCTAssertEqual(value.calculatedPlan?.targets.calories, 2580)
        value.gramsPerWeek = 400
        XCTAssertNil(value.calculatedPlan)
        XCTAssertNotNil(value.goalIssue)
        value.gramsPerWeek = 200
        value.direction = .gain
        XCTAssertNil(value.calculatedPlan)
        value.goalWeight = "79"
        let plan = try XCTUnwrap(value.calculatedPlan)
        XCTAssertEqual(plan.targets.calories, 3020)
        XCTAssertEqual(GoalTimeline(weight: plan.start, goal: plan.goal, direction: plan.direction, pace: plan.pace)?.days, 70)
    }

    func testCalculatedPlanIsDatedWithoutSavingAProfileOrFictitiousWeighIn() throws {
        for goal in CoachGoal.allCases {
            try withDiary { store, url in
                var value = draft
                value.direction = goal
                value.goalWeight = goal == .lose ? "75" : "79"
                let plan = try XCTUnwrap(value.calculatedPlan)
                XCTAssertEqual(plan.save(in: store, today: today), .saved)
                let reopened = Diary(url: url)
                XCTAssertTrue(reopened.preparePlan(today: today))
                XCTAssertEqual(reopened.targets(on: today), plan.targets)
                XCTAssertEqual(reopened.targets(on: today)?.macros?.fiber, NutrientGuide.dailyFibreGrams)
                XCTAssertNil(reopened.targets(on: "2026-12-17"))
                XCTAssertEqual(reopened.weeklyPlan?.reviews.count, 0)
                XCTAssertEqual(reopened.weeklyPlan?.nextReviewDay, "2026-12-25")
                XCTAssertEqual(reopened.settings.baseline, 2800)
                XCTAssertEqual(reopened.settings.automatic, false)
                XCTAssertEqual(reopened.settings.manualTargets, false)
                XCTAssertTrue(reopened.weights.isEmpty)
                if goal == .maintain {
                    XCTAssertEqual(reopened.settings.weightRange?.lower, 76.5)
                    XCTAssertEqual(reopened.settings.weightRange?.upper, 77.5)
                    XCTAssertNil(reopened.settings.planningWeight)
                } else {
                    XCTAssertEqual(reopened.settings.goalWeight, plan.goal)
                    XCTAssertEqual(reopened.settings.planningWeight?.kg, 77)
                    XCTAssertNil(reopened.settings.planningWeight?.value(on: "2026-12-19", reference: nil))
                }
                let data = try JSONEncoder().encode(reopened.settings)
                let settings = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertTrue(Set(settings.keys).isDisjoint(with: ["age", "height", "sex", "activity"]))
            }
        }
    }

    func testManualTargetsRemainFixedAndBlankNutrientsStayBlank() throws {
        var value = draft
        value.manual.calories = "1499"
        XCTAssertNil(value.manualPlan)
        value.manual.calories = "2300"
        value.manual.protein = "120,5"
        value.manual.fat = "60"
        value.manual.carbs = "100"
        XCTAssertNil(value.manualPlan)
        value.manual.carbs = ""
        value.manual.fibre = "-1"
        XCTAssertNil(value.manualPlan)
        value.manual.fibre = ""
        let plan = try XCTUnwrap(value.manualPlan)
        try withDiary { store, url in
            XCTAssertEqual(plan.save(in: store, today: today), .saved)
            let reopened = Diary(url: url)
            XCTAssertTrue(reopened.preparePlan(today: today))
            XCTAssertEqual(reopened.targets(on: today), DailyTargets(calories: 2300, macros: MacroTargets(protein: 120.5, fat: 60)))
            XCTAssertEqual(reopened.settings.manualTargets, true)
            XCTAssertNil(reopened.settings.baseline)
            XCTAssertNil(reopened.settings.maintenanceWeight)
            XCTAssertFalse(reopened.processPlan(today: "2026-12-25"))
        }
    }

    func testLogOnlyDoesNotGetDefaultFibreOrCaloriesAfterHealthImport() throws {
        try withDiary { store, url in
            XCTAssertEqual(StartingPlan.logOnly.save(in: store, today: today), .saved)
            store.setHealthSettings(HealthSettings(enabled: true))
            var samples = [HealthSample]()
            for day in -21...0 {
                let date = try XCTUnwrap(Day.calendar.date(byAdding: .day, value: day, to: Day.date(today)))
                samples.append(HealthSample(id: UUID(), metric: .weight, value: 77, date: date,
                                            sourceID: "test", sourceName: "Test"))
                samples.append(HealthSample(id: UUID(), metric: .energy, value: 2300, date: date,
                                            sourceID: "test", sourceName: "Test"))
            }
            XCTAssertTrue(store.applyHealthSnapshot(samples, at: Day.date(today)))
            let reopened = Diary(url: url)
            XCTAssertTrue(reopened.preparePlan(today: today))
            XCTAssertEqual(reopened.weights[today], 77)
            XCTAssertEqual(reopened.weeklyProposal(today: today).coach.supportedExpenditure, 2300)
            XCTAssertEqual(reopened.weeklyProposal(today: today).suggested, DailyTargets())
            XCTAssertEqual(reopened.targets(on: today), DailyTargets())
            XCTAssertNil(reopened.reviewNotice(today: "2026-12-25"))
        }
    }

    func testLateRestoreRequiresConsentForTheSameRevision() throws {
        try withDiary { store, _ in
            let proposal = try XCTUnwrap(draft.calculatedPlan)
            let previous = StartingPlan(targets: DailyTargets(calories: 2200))
            XCTAssertEqual(previous.save(in: store, today: today), .saved)
            let revision = store.stateRevision
            XCTAssertEqual(proposal.save(in: store, today: today), .existingPlan(revision: revision))
            XCTAssertEqual(StartingPlan.logOnly.save(in: store, today: today), .existingPlan(revision: revision))
            XCTAssertEqual(store.targets(on: today), previous.targets)
            store.setWeight(76, day: today)
            XCTAssertEqual(proposal.save(in: store, today: today, replacing: revision), .existingPlan(revision: store.stateRevision))
            XCTAssertEqual(store.targets(on: today), previous.targets)
            XCTAssertEqual(proposal.save(in: store, today: today, replacing: store.stateRevision), .saved)
            XCTAssertEqual(store.targets(on: today), proposal.targets)
            XCTAssertEqual(store.weights[today], 76)
        }
    }
}
