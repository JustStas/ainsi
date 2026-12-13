import Foundation

/// Historical daily means. The open day is never a member of a nutrition period.
struct ProgressNutrition: Sendable {
    struct Input: Sendable {
        let today: String
        let weights: [String: Double]
        let snapshots: [TargetSnapshot]
        let days: Set<String>
        let nutrition: @Sendable (Date) -> DayNutrition
    }

    struct Bin: Sendable {
        let start, end: String
        let intake, pairedIntake, burn, target, balance: Double?
        let logged, paired: Int
    }

    let days: Int
    let bins: [Bin]
    private let totals: Totals
    static let empty = Self(days: 0, bins: [], totals: Totals())

    var logged: Int { totals.intake.count }
    var paired: Int { totals.pairedIntake.count }
    var intake: Double? { totals.intake.mean }
    var pairedIntake: Double? { totals.pairedIntake.mean }
    var burn: Double? { totals.pairedBurn.mean }
    var balance: Double? { totals.balance }
    var target: Double? { totals.target.mean }
    var protein: Double? { totals.protein.mean }
    var fat: Double? { totals.fat.mean }
    var carbs: Double? { totals.carbs.mean }
    var proteinDays: Int { totals.protein.count }
    var fatDays: Int { totals.fat.count }
    var carbsDays: Int { totals.carbs.count }

    private struct Mean: Sendable {
        var sum = 0.0
        var count = 0
        var mean: Double? { count > 0 && sum.isFinite ? sum / Double(count) : nil }

        mutating func add(_ value: Double?, days: Int = 1) {
            guard let value else { return }
            sum += value * Double(days)
            count += days
        }
    }

    private struct Totals: Sendable {
        var intake = Mean(), burn = Mean(), target = Mean()
        var pairedIntake = Mean(), pairedBurn = Mean()
        var protein = Mean(), fat = Mean(), carbs = Mean()

        var balance: Double? {
            guard let eaten = pairedIntake.mean, let spent = pairedBurn.mean else { return nil }
            return eaten - spent
        }

        mutating func add(_ sample: Sample) {
            // Keep the expenditure line through missing meals, but compare only matched dates.
            burn.add(sample.burn)
            guard let value = sample.intake else { return }
            intake.add(value)
            protein.add(sample.protein)
            fat.add(sample.fat)
            carbs.add(sample.carbs)
            if let spent = sample.burn {
                pairedIntake.add(value)
                pairedBurn.add(spent)
            }
        }
    }

    private struct Sample {
        var intake, protein, fat, carbs, burn: Double?
    }

    static func reports(_ input: Input) -> [WeightHistory.Range: Self] {
        let calendar = Day.calendar
        let today = Day.date(input.today)
        func offset(_ day: String) -> Int? {
            guard day < input.today, WeeklyPlan.isValidDay(day) else { return nil }
            return calendar.dateComponents([.day], from: today, to: Day.date(day)).day
        }
        func key(_ offset: Int) -> String {
            Day.key(calendar.date(byAdding: .day, value: offset, to: today)!)
        }

        var samples = [Int: Sample]()
        for day in input.days {
            if Task.isCancelled { return [:] }
            guard let index = offset(day) else { continue }
            let entry = input.nutrition(Day.date(day))
            guard entry.qualifiesForAverage, case .complete(let kcal) = entry.amount(\.kcal),
                  (0...20_000).contains(kcal) else { continue }
            func grams(_ field: KeyPath<Food, Double?>) -> Double? {
                guard case .complete(let value) = entry.amount(field), value >= 0 else { return nil }
                return value
            }
            samples[index] = Sample(intake: kcal, protein: grams(\.protein), fat: grams(\.fat), carbs: grams(\.carbs))
        }
        let earliest = samples.keys.min() ?? 0
        let points = input.weights.compactMap { day, kg -> WeightPoint? in
            guard let index = offset(day), index >= earliest - 28 else { return nil }
            return WeightPoint(day: day, offset: index, kg: kg)
        }
        let estimates = Coach.expenditureHistory(points: points, meals: samples.compactMapValues(\.intake))
        for (index, value) in estimates {
            samples[index, default: Sample()].burn = value
        }

        // A target remains in effect until the next snapshot, even on unlogged days.
        // Intersect spans rather than materialising every day of a sparse diary.
        var targets = [(span: Range<Int>, value: Double)]()
        var end = 0
        for snapshot in input.snapshots.sorted(by: { $0.effectiveDay > $1.effectiveDay }) {
            guard let start = offset(snapshot.effectiveDay) else { continue }
            if let value = snapshot.targets.calories, Coach.energyRange.contains(value) {
                targets.append((start..<end, Double(value)))
            }
            end = start
        }

        let offsets = samples.keys.sorted()
        var reports = [WeightHistory.Range: Self]()
        for period in WeightHistory.Range.allCases {
            if Task.isCancelled { return [:] }
            let days = period == .all ? -earliest : period.rawValue
            guard days > 0 else { reports[period] = .empty; continue }
            let width: Int = switch period {
            case .week, .month: 1
            case .quarter: 7
            case .year: 14
            case .all: max(1, (days + 27) / 28)
            }
            // Anchor the last bin at yesterday and let the first absorb a short remainder.
            let count = max(1, (days + width / 2) / width)
            var totals = Totals(), bins = [Bin]()
            var remaining = offsets[...].drop(while: { $0 < -days })
            for i in (0..<count).reversed() {
                let start = i == count - 1 ? -days : -(i + 1) * width
                let end = -i * width
                var bin = Totals()
                while let index = remaining.first, index < end {
                    remaining.removeFirst()
                    if let sample = samples[index] {
                        totals.add(sample)
                        bin.add(sample)
                    }
                }
                for target in targets {
                    let overlap = target.span.clamped(to: start..<end).count
                    bin.target.add(target.value, days: overlap)
                    totals.target.add(target.value, days: overlap)
                }
                bins.append(Bin(start: key(start), end: key(end - 1),
                                intake: bin.intake.mean, pairedIntake: bin.pairedIntake.mean,
                                burn: bin.pairedBurn.mean ?? bin.burn.mean, target: bin.target.mean,
                                balance: bin.balance, logged: bin.intake.count, paired: bin.pairedIntake.count))
            }
            reports[period] = Self(days: days, bins: bins, totals: totals)
        }
        return reports
    }
}
