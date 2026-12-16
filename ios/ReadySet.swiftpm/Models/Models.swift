import Foundation

/// 직장 구분 색상 (데이터에는 이름만 저장)
enum WorkplaceColor: String, CaseIterable, Hashable {
    case blue, green, orange, purple, pink, teal
}

/// 직장 (예: Café A)
struct Workplace: Identifiable, Hashable {
    let id: UUID
    var name: String              // 직장 이름: "Café A"
    var nameOnSchedule: String    // 기본 이름 (Manage Workplaces의 Employee name): "Taylor"
    var aliases: [String]         // Review에서 사용자가 고른 이름표들 (자동 매칭용, 화면에는 안 보임)
    var color: WorkplaceColor     // 구분 색상
    var closingMinutes: Int?      // 마감 시간 (자정부터 몇 분): 22시 = 1320. 모르면 nil
    var wages: [WageRate]         // 시급 기록 (적용 시작일 순서와 상관없이 저장). 비어 있으면 시급 없음
    var breakRule: BreakRule      // 휴게 규칙
    var location: PlaceLocation?  // 직장 위치 (교통용). 모르면 nil
    var commute: Commute          // 이 직장만의 기상 시간, 출퇴근 버스
    
    init(
        id: UUID = UUID(),
        name: String,
        nameOnSchedule: String = "",
        aliases: [String] = [],
        color: WorkplaceColor = .blue,
        closingMinutes: Int? = nil,
        wages: [WageRate] = [],
        breakRule: BreakRule = BreakRule(),
        location: PlaceLocation? = nil,
        commute: Commute = Commute()
    ) {
        self.id = id
        self.name = name
        self.nameOnSchedule = nameOnSchedule
        self.aliases = aliases
        self.color = color
        self.closingMinutes = closingMinutes
        self.wages = wages
        self.breakRule = breakRule
        self.location = location
        self.commute = commute
    }
}

/// 장소 (집·직장): 교통 경로의 출발지·도착지. 기기 안에만 저장해요
struct PlaceLocation: Codable, Hashable {
    var name: String              // "Calgary Public Library"
    var address: String           // "800 3 St SE, Calgary AB"
    var latitude: Double
    var longitude: Double
}

/// 시급 한 번: startsOn 날짜부터 시작한 근무에 적용돼요.
/// 금액은 센트 정수로 저장해요 ($17.50 = 1750). 소수점 오차를 막기 위해서예요.
struct WageRate: Codable, Hashable, Identifiable {
    var id = UUID()
    var cents: Int
    var startsOn: Date            // 적용 시작일 (그날 0시, 기기 시간대)
}

/// 직장의 휴게 규칙. 기본값은 "휴게 없음"
struct BreakRule: Codable, Hashable {
    var minutes = 0               // 휴게 시간(분). 0이면 휴게 없음
    var isPaid = false            // 유급이면 그대로, 무급이면 근무 시간·수입에서 빼요
    var minShiftMinutes = 0       // 이 길이(분) 이상인 근무에만 적용. 0이면 모든 근무
}

/// 근무 1회
struct Shift: Identifiable, Hashable {
    let id: UUID
    var workplace: Workplace
    var start: Date               // 근무 시작 (날짜 + 시간)
    var end: Date                 // 근무 종료 (밤샘 근무면 다음 날)
    var wakeUpAlarmOff: Bool      // 이 근무만 기상 알람 끔
    var remindersOff: Bool        // 이 근무만 리마인더 끔
    
    init(id: UUID = UUID(), workplace: Workplace, start: Date, end: Date,
         wakeUpAlarmOff: Bool = false, remindersOff: Bool = false) {
        self.id = id
        self.workplace = workplace
        self.start = start
        self.end = end
        self.wakeUpAlarmOff = wakeUpAlarmOff
        self.remindersOff = remindersOff
    }
}

/// 알람 소리 선택지
enum AlarmSound: String, CaseIterable, Hashable, Codable {
    case standard, gentleMorning, chime, classicAlarm, digitalBeep
    
    var displayName: String {
        switch self {
        case .standard:      "Default"
        case .gentleMorning: "Gentle Morning"
        case .chime:         "Chime"
        case .classicAlarm:  "Classic Alarm"
        case .digitalBeep:   "Digital Beep"
        }
    }
}

/// 앱 전체 알람·알림 설정 (Settings 탭)
struct AlarmSettings: Hashable, Codable {
    var wakeUpMinutesBefore = 120                 // 기상 알람: 근무 몇 분 전
    var sound: AlarmSound = .standard             // 기상 알람 소리
    var remindersEnabled = true                   // 리마인더 켜기/끄기
    var reminderMinutesBefore: [Int] = [12 * 60]  // 리마인더: 근무 몇 분 전 (최대 3개)
}

extension AlarmSettings {
    private enum CodingKeys: String, CodingKey {
        case wakeUpMinutesBefore, sound, remindersEnabled, reminderMinutesBefore
    }
    
    /// 읽을 수 없는 항목만 기본값으로. (앱 업데이트로 항목이 늘거나 바뀌어도 사용자가 정한
    /// 알람 시간까지 통째로 초기화되면 안 돼요)
    init(from decoder: Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? saved.decode(Int.self, forKey: .wakeUpMinutesBefore) { wakeUpMinutesBefore = value }
        if let value = try? saved.decode(AlarmSound.self, forKey: .sound) { sound = value }
        if let value = try? saved.decode(Bool.self, forKey: .remindersEnabled) { remindersEnabled = value }
        if let value = try? saved.decode([Int].self, forKey: .reminderMinutesBefore) { reminderMinutesBefore = value }
    }
}
