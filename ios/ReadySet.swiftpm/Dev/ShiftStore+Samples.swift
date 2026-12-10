import Foundation

// 프리뷰와 개발용 메뉴에서만 쓰는 샘플 데이터
extension ShiftStore {
    /// 프리뷰용 테스트 데이터
    static var sample: ShiftStore {
        ShiftStore(shifts: SampleData.shifts, workplaces: [SampleData.cafe, SampleData.restaurant])
    }
    
    /// 비어 있을 때만 테스트 데이터 넣기
    func loadSampleData() {
        guard workplaces.isEmpty, shifts.isEmpty else { return }
        insert(SampleData.cafe)
        insert(SampleData.restaurant)
        addShifts(SampleData.shifts)
    }
}
