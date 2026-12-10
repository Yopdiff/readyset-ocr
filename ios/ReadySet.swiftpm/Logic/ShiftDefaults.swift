import Foundation

/// 새 근무를 직접 추가할 때 미리 채워 두는 값 (사용자가 얼마든지 바꿀 수 있어요)
enum ShiftDefaults {
    /// 기본 근무 길이: 3시간.
    /// 앨버타 등에서는 출근하면 최소 3시간치 급여를 받아서 짧은 근무도 보통 3시간이에요.
    /// 다만 3시간보다 짧은 근무(분할 근무 등)도 합법이라 막지 않아요. 기본값일 뿐이에요.
    static let length: TimeInterval = 3 * 3600
    
    /// 기본 시작 시각: 오늘이면 다음 정각(이미 지난 시각으로 시작하지 않게), 다른 날이면 오전 9시
    static func start(on day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        if calendar.isDate(day, inSameDayAs: now) {
            let thisHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
            return calendar.date(byAdding: .hour, value: 1, to: thisHour) ?? now
        }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }
}
