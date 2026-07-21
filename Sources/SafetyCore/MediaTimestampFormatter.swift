import Foundation

public enum MediaTimestampFormatter {
    public static func string(
        for date: Date,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let timeFormatter = formatter(
            format: "HH:mm",
            calendar: calendar
        )
        let startOfToday = calendar.startOfDay(for: now)
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(timeFormatter.string(from: date))"
        }

        if let dayBeforeYesterday = calendar.date(byAdding: .day, value: -2, to: startOfToday),
           calendar.isDate(date, inSameDayAs: dayBeforeYesterday) {
            return "前天 \(timeFormatter.string(from: date))"
        }

        return formatter(format: "yyyy/MM/dd HH:mm", calendar: calendar).string(from: date)
    }

    private static func formatter(format: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "zh-Hans")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }
}
