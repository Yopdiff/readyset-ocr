import Foundation
import SwiftData

/// 기기에 저장되는 직장
@Model
final class WorkplaceRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var nameOnSchedule: String
    var aliases: [String]
    var colorName: String      // WorkplaceColor의 이름 ("orange")
    var isArchived: Bool       // 삭제한 직장: 목록에선 숨기고, 기존 근무를 위해 보관
    var createdAt: Date        // 목록 순서용
    var closingMinutes: Int?   // 마감 시간 (자정부터 몇 분). 모르면 nil
    // Phase 3: 시급·휴게. 모두 기본값이 있어서, 예전에 저장된 직장도 그대로 열려요 (기존 데이터 유지)
    var wagesData: Data? = nil          // [WageRate]를 JSON으로 저장. nil이면 시급 없음
    var breakMinutes: Int = 0
    var breakIsPaid: Bool = false
    var breakMinShiftMinutes: Int = 0
    // Phase 4 준비: 직장 위치 (PlaceLocation JSON). 기본값 nil이라 기존 데이터 그대로
    var locationData: Data? = nil
    // 이 직장만의 기상 시간, 출퇴근 버스 (Commute JSON). 기본값 nil이라 기존 데이터 그대로
    var commuteData: Data? = nil
    
    init(from workplace: Workplace) {
        self.id = workplace.id
        self.name = workplace.name
        self.nameOnSchedule = workplace.nameOnSchedule
        self.aliases = workplace.aliases
        self.colorName = workplace.color.rawValue
        self.isArchived = false
        self.createdAt = .now
        self.closingMinutes = workplace.closingMinutes
        self.wagesData = encodeWages(workplace.wages)
        self.breakMinutes = workplace.breakRule.minutes
        self.breakIsPaid = workplace.breakRule.isPaid
        self.breakMinShiftMinutes = workplace.breakRule.minShiftMinutes
        self.locationData = encodeLocation(workplace.location)
        self.commuteData = encodeCommute(workplace.commute)
    }
    
    func update(from workplace: Workplace) {
        name = workplace.name
        nameOnSchedule = workplace.nameOnSchedule
        aliases = workplace.aliases
        colorName = workplace.color.rawValue
        closingMinutes = workplace.closingMinutes
        wagesData = encodeWages(workplace.wages)
        breakMinutes = workplace.breakRule.minutes
        breakIsPaid = workplace.breakRule.isPaid
        breakMinShiftMinutes = workplace.breakRule.minShiftMinutes
        commuteData = encodeCommute(workplace.commute)
        locationData = encodeLocation(workplace.location)
    }
}

/// 시급 기록 → JSON (비어 있으면 nil)
private func encodeWages(_ wages: [WageRate]) -> Data? {
    wages.isEmpty ? nil : try? JSONEncoder().encode(wages)
}

/// JSON → 시급 기록 (없거나 읽을 수 없으면 빈 목록)
private func decodeWages(_ data: Data?) -> [WageRate] {
    guard let data else { return [] }
    return (try? JSONDecoder().decode([WageRate].self, from: data)) ?? []
}

/// 위치 → JSON (없으면 nil)
private func encodeLocation(_ location: PlaceLocation?) -> Data? {
    location.flatMap { try? JSONEncoder().encode($0) }
}

/// JSON → 위치 (없거나 읽을 수 없으면 nil)
private func decodeLocation(_ data: Data?) -> PlaceLocation? {
    data.flatMap { try? JSONDecoder().decode(PlaceLocation.self, from: $0) }
}

/// 출퇴근 정보 → JSON (비어 있으면 nil)
private func encodeCommute(_ commute: Commute) -> Data? {
    commute.isEmpty ? nil : try? JSONEncoder().encode(commute)
}

/// JSON → 출퇴근 정보 (없거나 읽을 수 없으면 빈 값 → 기본 기상 알람)
private func decodeCommute(_ data: Data?) -> Commute {
    data.flatMap { try? JSONDecoder().decode(Commute.self, from: $0) } ?? Commute()
}

/// 기기에 저장되는 근무
@Model
final class ShiftRecord {
    @Attribute(.unique) var id: UUID
    var start: Date
    var end: Date
    var workplace: WorkplaceRecord?    // 이 근무의 직장 (연결)
    var wakeUpAlarmOff: Bool = false   // 이 근무만 기상 알람 끔
    var remindersOff: Bool = false     // 이 근무만 리마인더 끔
    
    init(from shift: Shift, workplace: WorkplaceRecord?) {
        self.id = shift.id
        self.start = shift.start
        self.end = shift.end
        self.workplace = workplace
        self.wakeUpAlarmOff = shift.wakeUpAlarmOff
        self.remindersOff = shift.remindersOff
    }
    
    /// 화면용 근무의 값을 이 기록에 덮어써요. Shift에 항목을 더하면 여기 한 곳만 고치면 돼요 (init과 같이).
    func update(from shift: Shift, workplace: WorkplaceRecord?) {
        start = shift.start
        end = shift.end
        self.workplace = workplace
        wakeUpAlarmOff = shift.wakeUpAlarmOff
        remindersOff = shift.remindersOff
    }
}

/// 저장된 근무 → 화면용 Shift. 직장 연결이 끊긴 근무도 버리지 않아요 (버리면 그 근무의 알람이 조용히 사라져요)
extension Shift {
    init(record: ShiftRecord, orphanWorkplace: Workplace) {
        self.init(id: record.id,
                  workplace: record.workplace.map { Workplace(record: $0) } ?? orphanWorkplace,
                  start: record.start, end: record.end,
                  wakeUpAlarmOff: record.wakeUpAlarmOff, remindersOff: record.remindersOff)
    }
}

/// 저장된 직장 → 화면용 Workplace
extension Workplace {
    init(record: WorkplaceRecord) {
        self.init(
            id: record.id,
            name: record.name,
            nameOnSchedule: record.nameOnSchedule,
            aliases: record.aliases,
            color: WorkplaceColor(rawValue: record.colorName) ?? .blue,
            closingMinutes: record.closingMinutes,
            wages: decodeWages(record.wagesData),
            breakRule: BreakRule(
                minutes: record.breakMinutes,
                isPaid: record.breakIsPaid,
                minShiftMinutes: record.breakMinShiftMinutes
            ),
            location: decodeLocation(record.locationData),
            commute: decodeCommute(record.commuteData)
        )
    }
}
