import SwiftUI
import SwiftData

/// 앱 전체가 함께 쓰는 근무·직장·설정 저장소
/// 화면은 이 저장소만 보고, 실제 저장(SwiftData·UserDefaults)은 이 안에서 처리
@MainActor
final class ShiftStore: ObservableObject {
    @Published private(set) var shifts: [Shift]
    @Published private(set) var workplaces: [Workplace]       // 보관(삭제)된 직장은 제외
    @Published var alarmSettings: AlarmSettings {
        didSet { saveAlarmSettings() }
    }
    /// 기기 저장소를 열지 못해서 임시(메모리) 저장소로 돌고 있는지.
    /// 이때는 저장도 안 되고 알람·리마인더도 예약되지 않아요 → 화면에서 알려 줘야 해요.
    @Published private(set) var isUsingTemporaryStorage = false
    /// 알람(AlarmKit)·알림 권한 상태: 거절됐으면 화면에서 알려 줘요 (조용히 안 울리면 안 되니까)
    @Published private(set) var alarmAccess: AccessState = .unknown
    @Published private(set) var reminderAccess: AccessState = .unknown
    
    /// 알람이 지금 실제로 걸리지 않는 이유 (nil이면 정상). 모든 화면이 같은 문구를 쓰도록 한 곳에서 정해요.
    var alarmsNotSetReason: String? {
        if isUsingTemporaryStorage { return "Not set: your shifts can't be saved right now" }
        switch alarmAccess {
        case .denied:      return "Not set: alarms are off in Settings"
        case .unavailable: return "Not set in this test build"
        case .unknown, .allowed: return nil
        }
    }

    /// 알람 권한은 있는데 예약에 실패한 근무들. 앱을 열 때마다 다시 시도해요
    @Published private(set) var failedAlarmShiftIDs: Set<UUID> = []
    /// 지웠어야 할 알람을 못 지워서, 엉뚱한 때 울릴 수 있는지
    @Published private(set) var hasLeftoverAlarm = false
    /// 예약하지 못한 리마인더가 있는지
    @Published private(set) var hasFailedReminders = false
    /// 마지막 변경을 기기에 저장하지 못했는지 (앱을 닫으면 사라질 수 있음)
    @Published private(set) var hasUnsavedChanges = false
    
    /// 이 근무의 알람이 걸리지 않은 이유 (전체 이유 + 이 근무만 예약에 실패한 경우). nil이면 정상
    func alarmNotSetReason(for shiftID: UUID?) -> String? {
        if let alarmsNotSetReason { return alarmsNotSetReason }
        if let shiftID, failedAlarmShiftIDs.contains(shiftID) { return "Not set: something went wrong" }
        return nil
    }
    
    private let container: ModelContainer?                    // nil이면 저장 안 함 (프리뷰용)
    private var context: ModelContext? { container?.mainContext }
    private let syncer: AlarmSyncer?                          // nil이면 알람·리마인더를 건드리지 않음
    private let defaults: UserDefaults
    private let save: (ModelContext) throws -> Void           // 테스트에서 저장 실패를 흉내 낼 수 있게
    private var syncTask: Task<Void, Never>?                  // 알람·리마인더 다시 맞추는 작업
    private var syncCount = 0                                 // 몇 번째 작업인지 (밀린 작업은 건너뛰고 마지막만 해요)
    
    // MARK: - 만들기
    
    /// 메모리에만 있는 저장소 (프리뷰·테스트용, 저장 안 함)
    init(shifts: [Shift] = [], workplaces: [Workplace] = [], alarmSettings: AlarmSettings = AlarmSettings()) {
        self.container = nil
        self.syncer = nil
        self.defaults = .standard
        self.save = { try $0.save() }
        self.shifts = shifts
        self.workplaces = workplaces
        self.alarmSettings = alarmSettings
    }
    
    /// 기기에 저장된 데이터로 시작. 하나라도 읽지 못하면 실패해요:
    /// "근무 없음"으로 시작하면 이미 예약된 알람을 전부 취소해 버리기 때문이에요.
    init(container: ModelContainer, syncer: AlarmSyncer, defaults: UserDefaults = .standard,
         save: @escaping (ModelContext) throws -> Void = { try $0.save() }) throws {
        let context = container.mainContext
        let workplaceRecords = try context.fetch(
            FetchDescriptor<WorkplaceRecord>(sortBy: [SortDescriptor(\.createdAt)]))
        let shiftRecords = try context.fetch(
            FetchDescriptor<ShiftRecord>(sortBy: [SortDescriptor(\.start)]))
        
        self.container = container
        self.syncer = syncer
        self.defaults = defaults
        self.save = save
        self.workplaces = workplaceRecords
            .filter { !$0.isArchived }
            .map { Workplace(record: $0) }
        self.shifts = shiftRecords.map { record in
            // 직장 연결이 끊긴 근무도 버리지 않아요 (버리면 그 근무의 알람이 조용히 사라져요)
            Shift(id: record.id,
                  workplace: record.workplace.map { Workplace(record: $0) } ?? Self.unknownWorkplace,
                  start: record.start, end: record.end,
                  wakeUpAlarmOff: record.wakeUpAlarmOff, remindersOff: record.remindersOff)
        }
        self.alarmSettings = Self.loadAlarmSettings(from: defaults)
        
        scheduleReminderSync()    // 앱을 켤 때 한 번 맞추기
    }
    
    /// 저장소를 열고, 열거나 읽지 못하면 메모리 저장소로 대신 시작.
    /// 이때는 알람을 건드리지 않아서, 전에 예약된 알람은 그대로 울려요.
    static func open(syncer: AlarmSyncer, defaults: UserDefaults = .standard,
                     makeContainer: () throws -> ModelContainer) -> ShiftStore {
        do {
            return try ShiftStore(container: makeContainer(), syncer: syncer, defaults: defaults)
        } catch {
            print("⚠️ Could not open saved data: \(error)")
            let store = ShiftStore()
            store.isUsingTemporaryStorage = true
            return store
        }
    }
    
    // MARK: - 이름
    
    /// 처음 보는 근무표에서 "추천"할 때 쓸 기본 이름들
    /// 온보딩에서 입력한 이름도 함께 써요 (직장을 아직 하나도 안 만든 첫 사용 때 특히 필요)
    func suggestionNames(for workplace: Workplace?) -> [String] {
        var names = workplace.map { [$0.nameOnSchedule] } ?? workplaces.map(\.nameOnSchedule)
        names.append(defaults.string(forKey: AppStorageKey.userName) ?? "")
        var seen = Set<String>()
        return names
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
    
    /// Review에서 확인된 이름표를 직장에 기억 (이미 있으면 건너뜀)
    func addAlias(_ label: String, to workplaceID: UUID) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty,
              var workplace = workplaces.first(where: { $0.id == workplaceID }),
              !workplace.aliases.contains(where: { isSameName($0, label) })
        else { return }
        
        workplace.aliases.append(label)
        updateWorkplace(workplace)
    }

    /// 잘못 고른 이름표 지우기 (Manage Workplaces). 다음 근무표부터 이 이름으로 자동 매칭하지 않아요
    func removeAlias(_ label: String, from workplaceID: UUID) {
        guard var workplace = workplaces.first(where: { $0.id == workplaceID }) else { return }
        workplace.aliases.removeAll { isSameName($0, label) }
        updateWorkplace(workplace)
    }
    
    private func isSameName(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
    
    // MARK: - 직장
    
    @discardableResult
    func addWorkplace(name: String, nameOnSchedule: String) -> Workplace {
        let workplace = Workplace(name: name, nameOnSchedule: nameOnSchedule, color: nextAvailableColor)
        insert(workplace)
        return workplace
    }
    
    func insert(_ workplace: Workplace) {
        workplaces.append(workplace)
        context?.insert(WorkplaceRecord(from: workplace))
        persist()
    }
    
    /// 직장 정보 수정 (그 직장의 근무에도 반영)
    func updateWorkplace(_ workplace: Workplace) {
        if let index = workplaces.firstIndex(where: { $0.id == workplace.id }) {
            workplaces[index] = workplace
        }
        for i in shifts.indices where shifts[i].workplace.id == workplace.id {
            shifts[i].workplace = workplace
        }
        workplaceRecord(workplace.id)?.update(from: workplace)
        persist()
    }
    
    /// 직장 삭제: 목록에서 숨기고 보관. 지난 근무는 기록으로 남김
    /// - deleteFutureShifts: 앞으로의 근무(와 그 알람·리마인더)도 지울지 — 삭제 창에서 사용자가 골라요
    func deleteWorkplace(_ id: UUID, deleteFutureShifts: Bool = false, now: Date = .now) {
        workplaces.removeAll { $0.id == id }
        workplaceRecord(id)?.isArchived = true
        if deleteFutureShifts {
            for shift in futureShifts(of: id, after: now) {
                removeShiftWithoutSaving(shift.id)
            }
        }
        persist()
    }

    /// 이 직장의 앞으로 근무들 (아직 시작 전)
    func futureShifts(of workplaceID: UUID, after now: Date = .now) -> [Shift] {
        shifts.filter { $0.workplace.id == workplaceID && $0.start > now }
    }
    
    private var nextAvailableColor: WorkplaceColor {
        let used = Set(workplaces.map(\.color))
        return WorkplaceColor.allCases.first { !used.contains($0) }
        ?? WorkplaceColor.allCases[workplaces.count % WorkplaceColor.allCases.count]
    }
    
    // MARK: - 근무
    
    /// 근무 추가 (같은 직장·같은 시간 근무는 건너뜀). 실제로 추가된 개수를 돌려줌
    @discardableResult
    func addShifts(_ newShifts: [Shift]) -> Int {
        // 이미 저장된 근무와도, 같은 묶음 안의 앞선 근무와도 같으면 건너뜀 (안 그러면 알람·알림·급여가 두 배가 돼요)
        var fresh: [Shift] = []
        for new in newShifts {
            let isSame: (Shift) -> Bool = { $0.workplace.id == new.workplace.id && $0.start == new.start && $0.end == new.end }
            if !shifts.contains(where: isSame), !fresh.contains(where: isSame) { fresh.append(new) }
        }
        for shift in fresh {
            context?.insert(ShiftRecord(from: shift, workplace: existingOrNewRecord(for: shift.workplace)))
        }
        shifts.append(contentsOf: fresh)
        shifts.sort { $0.start < $1.start }
        persist()
        return fresh.count
    }

    /// 이 직장에서 이 기간 안에 시작하는, 이미 저장된 근무들
    func savedShifts(of workplaceID: UUID, startingIn interval: DateInterval) -> [Shift] {
        shifts.filter { $0.workplace.id == workplaceID && $0.start >= interval.start && $0.start < interval.end }
    }

    /// 근무표를 다시 올렸을 때: 이 직장의 이 기간 근무를 새 근무표의 근무로 바꿔요.
    /// (시간이 30분만 바뀌어도 근무와 알람이 두 개가 되거나, 빠진 근무가 남지 않게)
    /// 사용자가 꺼 둔 알람·리마인더는 같은 근무(시작 시각이 같음)에서 이어받아요.
    /// 시간이 바뀐 근무는 그날 옛 근무도 새 근무도 하나뿐일 때만 같은 근무로 봐요.
    /// 같은 날 근무가 여럿이면 짐작하지 않아요: 오전 근무 알람을 꺼 뒀다고 오후 근무 알람까지 꺼지면 안 돼요.
    @discardableResult
    func replaceShifts(of workplaceID: UUID, in interval: DateInterval, with newShifts: [Shift]) -> Int {
        let old = savedShifts(of: workplaceID, startingIn: interval)
        let calendar = Calendar.current
        var incoming = newShifts
        for i in incoming.indices {
            let day = incoming[i].start
            let oldThatDay = old.filter { calendar.isDate($0.start, inSameDayAs: day) }
            let newThatDay = newShifts.filter { calendar.isDate($0.start, inSameDayAs: day) }
            let same = oldThatDay.first { $0.start == incoming[i].start }
                ?? (oldThatDay.count == 1 && newThatDay.count == 1 ? oldThatDay.first : nil)
            if let same {
                incoming[i].wakeUpAlarmOff = same.wakeUpAlarmOff
                incoming[i].remindersOff = same.remindersOff
            }
        }
        for shift in old {
            removeShiftWithoutSaving(shift.id)
        }
        return addShifts(incoming)   // 여기서 저장 + 알람·리마인더 다시 맞춤
    }

    /// 목록과 기기 저장소에서 근무 하나 빼기 (저장·알람 동기화는 부른 쪽에서 한 번에)
    private func removeShiftWithoutSaving(_ id: UUID) {
        shifts.removeAll { $0.id == id }
        if let record = shiftRecord(id) {
            context?.delete(record)
        }
    }
    
    func updateShift(_ shift: Shift) {
        guard let index = shifts.firstIndex(where: { $0.id == shift.id }) else { return }
        shifts[index] = shift
        shifts.sort { $0.start < $1.start }
        
        if let record = shiftRecord(shift.id) {
            record.start = shift.start
            record.end = shift.end
            record.workplace = existingOrNewRecord(for: shift.workplace)
            record.wakeUpAlarmOff = shift.wakeUpAlarmOff
            record.remindersOff = shift.remindersOff
        }
        persist()
    }
    
    /// 이 근무만 기상 알람 켜기/끄기 (Home의 NEXT SHIFT 카드)
    func setWakeUpAlarm(isOn: Bool, for shiftID: UUID) {
        changeAlarmFlags(of: shiftID) { $0.wakeUpAlarmOff = !isOn }
    }
    
    /// 이 근무만 리마인더 켜기/끄기 (Home의 NEXT SHIFT 카드)
    func setReminders(isOn: Bool, for shiftID: UUID) {
        changeAlarmFlags(of: shiftID) { $0.remindersOff = !isOn }
    }
    
    /// 근무 하나의 알람 설정을 바꾸고 저장 → 알람·리마인더 다시 예약
    private func changeAlarmFlags(of shiftID: UUID, change: (inout Shift) -> Void) {
        guard let index = shifts.firstIndex(where: { $0.id == shiftID }) else { return }
        change(&shifts[index])
        if let record = shiftRecord(shiftID) {
            record.wakeUpAlarmOff = shifts[index].wakeUpAlarmOff
            record.remindersOff = shifts[index].remindersOff
        }
        persist()
    }
    
    func deleteShift(_ id: UUID) {
        shifts.removeAll { $0.id == id }
        if let record = shiftRecord(id) {
            context?.delete(record)
        }
        persist()
    }
    
    /// 같은 직장·같은 시간의 다른 근무가 이미 있는지
    func isDuplicate(_ shift: Shift) -> Bool {
        shifts.contains {
            $0.id != shift.id && $0.workplace.id == shift.workplace.id
            && $0.start == shift.start && $0.end == shift.end
        }
    }
    
    /// 시간이 겹치는 다른 근무들 (직장 상관없이)
    func overlappingShifts(start: Date, end: Date, excluding id: UUID?) -> [Shift] {
        shifts.filter { $0.id != id && $0.start < end && start < $0.end }
    }
    
    // MARK: - 개발용 (TODO: 출시 전 Settings의 Developer 구역과 함께 삭제)
    
    /// 모든 데이터 지우기
    func eraseAllData() {
        if let context {
            try? context.delete(model: ShiftRecord.self)
            try? context.delete(model: WorkplaceRecord.self)
            persist()
        }
        shifts = []
        workplaces = []
        alarmSettings = AlarmSettings()
    }
    
    // MARK: - 저장소 내부
    
    private func workplaceRecord(_ id: UUID) -> WorkplaceRecord? {
        let descriptor = FetchDescriptor<WorkplaceRecord>(predicate: #Predicate { $0.id == id })
        return try? context?.fetch(descriptor).first
    }
    
    /// 근무에 연결할 직장 기록. 없으면 만들어요 (연결이 빈 채로 저장되면 다음에 직장을 알 수 없어요)
    /// 직장 연결이 끊긴 근무가 모두 같은 직장으로 묶이게 ID를 고정해요 (앱을 켤 때마다 달라지면 다시 올린 근무표로 바꿀 수 없어요)
    static let unknownWorkplace = Workplace(id: UUID(uuidString: "00000000-0000-0000-0000-00000000DEAD")!, name: "Unknown workplace")
    
    private func existingOrNewRecord(for workplace: Workplace) -> WorkplaceRecord? {
        guard let context else { return nil }
        if let record = workplaceRecord(workplace.id) { return record }
        let record = WorkplaceRecord(from: workplace)
        record.isArchived = !workplaces.contains { $0.id == workplace.id }   // 목록에 없는 직장은 숨긴 채로
        context.insert(record)
        return record
    }
    
    private func shiftRecord(_ id: UUID) -> ShiftRecord? {
        let descriptor = FetchDescriptor<ShiftRecord>(predicate: #Predicate { $0.id == id })
        return try? context?.fetch(descriptor).first
    }
    
    /// 바뀐 내용을 기기에 저장 (프리뷰에서는 아무것도 안 함)
    /// 저장에 실패해도 알람은 화면에 보이는 근무대로 맞춰요. 저장은 앱으로 돌아올 때 다시 시도해요.
    private func persist() {
        saveToDevice()
        scheduleReminderSync()
    }
    
    private func saveToDevice() {
        guard let context else { return }
        do {
            try save(context)
            hasUnsavedChanges = false
        } catch {
            print("⚠️ Could not save: \(error)")
            hasUnsavedChanges = true
        }
    }
    
    // MARK: - 알람 설정 (UserDefaults)
    
    private static let alarmSettingsKey = "alarmSettings"
    
    private static func loadAlarmSettings(from defaults: UserDefaults) -> AlarmSettings {
        guard let data = defaults.data(forKey: alarmSettingsKey),
              let settings = try? JSONDecoder().decode(AlarmSettings.self, from: data)
        else { return AlarmSettings() }
        return settings
    }
    
    private func saveAlarmSettings() {
        guard container != nil else { return }   // 프리뷰는 저장 안 함
        if let data = try? JSONEncoder().encode(alarmSettings) {
            defaults.set(data, forKey: Self.alarmSettingsKey)
        }
        scheduleReminderSync()
    }
    
    // MARK: - 리마인더 알림
    
    /// 리마인더 알림을 지금 근무·설정에 맞게 다시 예약 (화면에서 직접 불러도 됨)
    func refreshReminders() {
        if hasUnsavedChanges { saveToDevice() }   // 지난번에 저장하지 못한 내용 다시 시도
        scheduleReminderSync()
    }
    
    /// 진행 중인 알람·리마인더 맞추기가 끝날 때까지 기다리기 (테스트용)
    func waitForSync() async {
        await syncTask?.value
    }
    
    /// 앞의 작업이 끝난 뒤 차례로 실행 → 여러 번 바뀌어도 마지막 상태로 맞춰짐
    private func scheduleReminderSync() {
        guard let syncer else { return }   // 프리뷰·임시 저장소는 알람을 건드리지 않음
        let previous = syncTask
        syncCount += 1
        let number = syncCount
        syncTask = Task { [weak self] in
            await previous?.value
            // 기다리는 동안 또 바뀌었으면 건너뛰기: 뒤의 작업이 마지막 상태로 맞춰요
            guard let self, number == self.syncCount else { return }
            // 알람(앱의 핵심)을 먼저: 권한 창이 연달아 뜰 때 더 중요한 알람 권한을 먼저 묻게
            let alarms = await syncer.syncAlarms(self.shifts, self.alarmSettings)
            self.alarmAccess = alarms.access
            self.failedAlarmShiftIDs = alarms.failedShiftIDs
            self.hasLeftoverAlarm = alarms.hasLeftoverAlarm
            
            let reminders = await syncer.syncReminders(self.shifts, self.alarmSettings)
            self.reminderAccess = reminders.access
            self.hasFailedReminders = reminders.failedCount > 0
        }
    }
}
