import Foundation
@testable import ReadySetCore

let cafe = Workplace(name: "Café A")

/// Local time on the test machine
func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, calendar: Calendar = .current) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

func shift(_ start: Date, hours: Double = 8, at workplace: Workplace = cafe, alarmOff: Bool = false, remindersOff: Bool = false) -> Shift {
    Shift(workplace: workplace, start: start, end: start.addingTimeInterval(hours * 3600),
          wakeUpAlarmOff: alarmOff, remindersOff: remindersOff)
}
