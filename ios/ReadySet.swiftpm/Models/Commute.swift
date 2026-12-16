import Foundation

/// 직장마다 다른 출퇴근 정보. 모두 선택 사항이에요 (기본값은 비어 있음)
struct Commute: Codable, Hashable {
    var wakeUp: WakeUpPlan? = nil   // 이 직장만의 기상 시간. nil이면 Settings의 기본 기상 알람
    var toWork: BusTrip? = nil      // 출근 버스
    var home: BusTrip? = nil        // 퇴근 버스
    
    var isEmpty: Bool { wakeUp == nil && toWork == nil && home == nil }
}

extension Commute {
    private enum CodingKeys: String, CodingKey { case wakeUp, toWork, home }
    
    /// 읽을 수 없는 항목만 비워요. (버스 정보의 모양이 바뀌어도 기상 시간까지 잃으면 안 돼요)
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        wakeUp = try? saved.decodeIfPresent(WakeUpPlan.self, forKey: .wakeUp)
        toWork = try? saved.decodeIfPresent(BusTrip.self, forKey: .toWork)
        home = try? saved.decodeIfPresent(BusTrip.self, forKey: .home)
    }
}

/// 기상 시간 = 근무 시작 - (준비 시간 + 이동 시간)
struct WakeUpPlan: Codable, Hashable {
    var getReadyMinutes: Int
    var travelMinutes: Int
    
    var totalMinutes: Int { getReadyMinutes + travelMinutes }
}

extension WakeUpPlan {
    /// 처음 켤 때: 지금 알람 시각과 똑같이 시작해요 (켜기만 했는데 알람이 바뀌면 안 돼요)
    init(matching totalMinutes: Int) {
        let travel = min(30, totalMinutes / 2)
        self.init(getReadyMinutes: totalMinutes - travel, travelMinutes: travel)
    }
}

/// 사용자가 고른 버스(또는 C트레인) 한 번: 노선 + 타는 곳 + 내리는 곳. 환승은 아직 없어요.
/// 집 주소나 위치는 받지 않아요.
struct BusTrip: Codable, Hashable {
    var cityID: String            // "calgary" (시간표 폴더 이름)
    var routeID: String           // 시간표 파일 이름: "3"
    var routeName: String         // 화면에 보이는 번호: "3"
    var isTrain: Bool
    var fromStopID: String
    var fromStopName: String
    var toStopID: String
    var toStopName: String
    var walkBeforeMinutes: Int    // 출발지 → 타는 곳
    var walkAfterMinutes: Int     // 내리는 곳 → 도착지
    
    /// "Bus 3" / "CTrain 201"
    var vehicleName: String { "\(isTrain ? "CTrain" : "Bus") \(routeName)" }
}
