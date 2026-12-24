import Foundation

nonisolated struct Schedule: Codable, Equatable {
    enum Trigger: String, Codable, CaseIterable {
        case never, hours, darkMode
    }

    var trigger = Trigger.never
    /// Minutes after local midnight; the window may cross it.
    var start = 22 * 60
    var end = 7 * 60
    var level = KeyboardLevel.standardDim

    func isActive(at date: Date, isDarkMode: Bool, calendar: Calendar = .current) -> Bool {
        switch trigger {
        case .never:
            return false
        case .darkMode:
            return isDarkMode
        case .hours:
            guard start != end else { return false }
            let time = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
            return start < end ? (start..<end).contains(time) : time >= start || time < end
        }
    }

    /// The next time the clock changes `isActive`.
    func nextBoundary(after date: Date, calendar: Calendar = .current) -> Date? {
        guard trigger == .hours, start != end else { return nil }
        return [start, end].compactMap { minutes in
            calendar.nextDate(
                after: date,
                matching: DateComponents(hour: minutes / 60, minute: minutes % 60),
                matchingPolicy: .nextTime
            )
        }.min()
    }
}
