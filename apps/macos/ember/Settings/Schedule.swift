import Foundation

/// When to dim automatically: while any of the triggers applies.
nonisolated struct Schedule: Equatable {
    enum Trigger: String, Codable, CaseIterable {
        case hours, darkMode, nightShift
    }

    var triggers: Set<Trigger> = []
    /// Minutes after local midnight; the window may cross it.
    var start = 22 * 60
    var end = 7 * 60
    var brightness = Brightness.fixed(.standardDim)

    /// The chosen triggers that apply at a time.
    func active(
        at date: Date, isDarkMode: Bool, isNightShiftOn: Bool, calendar: Calendar = .current
    ) -> Set<Trigger> {
        triggers.filter { trigger in
            switch trigger {
            case .darkMode: isDarkMode
            case .nightShift: isNightShiftOn
            case .hours: isWithinHours(date, calendar)
            }
        }
    }

    private func isWithinHours(_ date: Date, _ calendar: Calendar) -> Bool {
        guard start != end else { return false }
        let time = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        return start < end ? (start..<end).contains(time) : time >= start || time < end
    }

    /// The next time the clock changes what is `active`.
    func nextBoundary(after date: Date, calendar: Calendar = .current) -> Date? {
        guard triggers.contains(.hours), start != end else { return nil }
        return [start, end].compactMap { minutes in
            calendar.nextDate(
                after: date,
                matching: DateComponents(hour: minutes / 60, minute: minutes % 60),
                matchingPolicy: .nextTime
            )
        }.min()
    }
}

nonisolated extension Schedule: Codable {
    /// Up to 1.0.3 there was one trigger, or "never", and always a level.
    private enum OldKeys: CodingKey { case trigger, level }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let old = try decoder.container(keyedBy: OldKeys.self)
        self.init()
        if let saved = try? container.decode(Set<Trigger>.self, forKey: .triggers) {
            triggers = saved
        } else if let trigger = try? old.decode(Trigger.self, forKey: .trigger) {
            triggers = [trigger]
        }
        start = (try? container.decode(Int.self, forKey: .start)) ?? start
        end = (try? container.decode(Int.self, forKey: .end)) ?? end
        brightness = (try? container.decode(Brightness.self, forKey: .brightness))
            ?? (try? old.decode(KeyboardLevel.self, forKey: .level)).map(Brightness.fixed)
            ?? brightness
    }
}
