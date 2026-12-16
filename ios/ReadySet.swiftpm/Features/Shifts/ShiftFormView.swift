import SwiftUI

/// 근무 추가·수정 화면 (My Shifts, Enter shifts manually에서 사용)
struct ShiftFormView: View {
    enum Mode {
        case add(Date)      // 이 날짜로 새 근무
        case edit(Shift)    // 이 근무 수정
    }
    
    let mode: Mode
    var onFinish: (() -> Void)? = nil   // 있으면 저장 후 이 동작 (없으면 이전 화면으로)
    
    @EnvironmentObject private var store: ShiftStore
    @EnvironmentObject private var tutorial: TutorialController
    @Environment(\.dismiss) private var dismiss
    
    @State private var workplaceID: UUID?
    @State private var day: Date
    @State private var startTime: Date
    @State private var endTime: Date
    @State private var lengthToKeep: TimeInterval     // 시작을 옮길 때 지킬 근무 길이
    @State private var isWakeUpAlarmOn: Bool        // 이 근무만 기상 알람 켜기/끄기
    @State private var areRemindersOn: Bool         // 이 근무만 리마인더 켜기/끄기
    
    @State private var isShowingNewWorkplace = false
    @State private var isEditingWorkplace = false
    @State private var isConfirmingDelete = false
    @State private var isShowingDuplicateAlert = false
    
    init(mode: Mode, onFinish: (() -> Void)? = nil) {
        self.mode = mode
        self.onFinish = onFinish
        
        switch mode {
        case .add(let date):
            // 오늘이면 다음 정각부터, 다른 날이면 오전 9시부터 3시간 (이미 지난 시각으로 시작하지 않게)
            let start = ShiftDefaults.start(on: date)
            _workplaceID = State(initialValue: nil)
            _day = State(initialValue: start)
            _startTime = State(initialValue: start)
            _endTime = State(initialValue: start.addingTimeInterval(ShiftDefaults.length))
            _lengthToKeep = State(initialValue: ShiftDefaults.length)
            _isWakeUpAlarmOn = State(initialValue: true)
            _areRemindersOn = State(initialValue: true)
        case .edit(let shift):
            _workplaceID = State(initialValue: shift.workplace.id)
            _day = State(initialValue: shift.start)
            _startTime = State(initialValue: shift.start)
            _endTime = State(initialValue: shift.end)
            _lengthToKeep = State(initialValue: shift.end.timeIntervalSince(shift.start))
            _isWakeUpAlarmOn = State(initialValue: !shift.wakeUpAlarmOff)
            _areRemindersOn = State(initialValue: !shift.remindersOff)
        }
    }
    
    // MARK: 계산 값
    
    private var originalShift: Shift? {
        if case .edit(let shift) = mode { return shift }
        return nil
    }
    
    private var isEditing: Bool { originalShift != nil }
    
    /// 선택지: 저장된 직장 + (수정 중인 근무의 직장이 삭제됐다면 그 직장도)
    private var workplaceOptions: [Workplace] {
        var options = store.workplaces
        if let original = originalShift?.workplace,
           !options.contains(where: { $0.id == original.id }) {
            options.append(original)
        }
        return options
    }
    
    private var selectedWorkplace: Workplace? {
        workplaceOptions.first { $0.id == workplaceID }
    }
    
    /// 수정할 수 있는 직장 (삭제된 직장은 수정 불가)
    private var editableWorkplace: Workplace? {
        store.workplaces.first { $0.id == workplaceID }
    }
    
    private var isShowingWorkplaceDialog: Bool {
        isShowingNewWorkplace || isEditingWorkplace
    }
    
    private var startDate: Date {
        CalendarMath.combine(day: day, time: startTime)
    }
    
    private var endDate: Date {
        CalendarMath.shiftEnd(start: startDate, endTime: endTime)
    }
    
    private var isOvernight: Bool {
        !Calendar.current.isDate(endDate, inSameDayAs: startDate)
    }
    
    /// 시작과 종료가 같은 시계 시각이면 안 됨
    private var isTimeValid: Bool {
        !CalendarMath.isSameClockTime(startTime, endTime)
    }
    
    private var canSave: Bool {
        selectedWorkplace != nil && isTimeValid
    }
    
    /// 저장하면 실제로 예약될 Wake-up 알람 (지난 알람, 앞 근무 중인 알람은 nil)
    private var wakeUpTime: Date? {
        WakeAlarmPlanner.wakeUpTime(for: draft, among: store.shifts, settings: store.alarmSettings)
    }

    /// 저장하면 생길 근무 (미리보기 계산용)
    private var draft: Shift {
        Shift(id: originalShift?.id ?? UUID(),
              workplace: selectedWorkplace ?? Workplace(name: ""),
              start: startDate,
              end: endDate)
    }

    /// 이 근무를 저장하면 Wake-up 알람이 빠지는 다른 근무들
    /// (그 알람 시각에 이 근무 중이거나 막 끝나서, 깨어 있다고 보고 건너뛰는 규칙 때문에)
    private var shiftsLosingAlarm: [Shift] {
        guard isTimeValid else { return [] }
        let draft = self.draft
        let settings = store.alarmSettings
        let after = store.shifts.filter { $0.id != draft.id } + [draft]
        return store.shifts.filter { other in
            other.id != draft.id && !other.wakeUpAlarmOff
            && WakeAlarmPlanner.wakeUpTime(for: other, among: store.shifts, settings: settings) != nil
            && WakeAlarmPlanner.wakeUpTime(for: other, among: after, settings: settings) == nil
        }
    }
    
    private var overlapping: Shift? {
        guard isTimeValid else { return nil }
        return store.overlappingShifts(start: startDate, end: endDate, excluding: originalShift?.id).first
    }
    
    // MARK: 화면
    
    var body: some View {
        Form {
            Section {
                Picker("Workplace", selection: $workplaceID) {
                    if workplaceID == nil {
                        Text("Choose").tag(UUID?.none)
                    }
                    ForEach(workplaceOptions) { workplace in
                        Text(workplace.name).tag(Optional(workplace.id))
                    }
                }
                if let editableWorkplace {
                    Button("Edit \(editableWorkplace.name)") {
                        withAnimation { isEditingWorkplace = true }
                    }
                }
                Button("+ New workplace") {
                    withAnimation { isShowingNewWorkplace = true }
                }
            } header: {
                Text("Workplace")
            } footer: {
                Text("You can also manage workplaces in Settings › Manage workplaces.")
            }
            
            Section {
                DatePicker("Date", selection: $day, displayedComponents: .date)
                DatePicker("Starts", selection: $startTime, displayedComponents: .hourAndMinute)
                DatePicker("Ends", selection: $endTime, displayedComponents: .hourAndMinute)
            } footer: {
                if !isTimeValid {
                    Text("The end time can't be the same as the start time.")
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isOvernight
                             ? "\(TextFormat.duration(from: startDate, to: endDate)) shift · Ends the next day, \(endDate.shortDayText)."
                             : "\(TextFormat.duration(from: startDate, to: endDate)) shift")
                    }
                }
            }
            
            // 이 근무만 알람·리마인더 끄기 (Home 카드의 스위치와 같은 값)
            Section {
                Toggle("Wake-up alarm", isOn: $isWakeUpAlarmOn)
                if store.alarmSettings.remindersEnabled {
                    Toggle("Shift reminders", isOn: $areRemindersOn)
                }
            } header: {
                Text("This shift")
            } footer: {
                if !isWakeUpAlarmOn {
                    Text("The wake-up alarm is off for this shift.")
                } else if let wakeUpTime, let reason = store.alarmNotSetReason(for: originalShift?.id) {
                    Text("Wake-up alarm: \(wakeUpTime.relativeDayTimeText(now: startDate)). \(reason).")
                } else if let wakeUpTime, !WakeAlarmPlanner.isWithinScheduleWindow(wakeUpTime) {
                    Text("Wake-up alarm: \(wakeUpTime.relativeDayTimeText(now: startDate)). \(WakeAlarmPlanner.laterNote).")
                } else if let wakeUpTime {
                    Text("Wake-up alarm: \(wakeUpTime.relativeDayTimeText(now: startDate)).")
                } else {
                    Text("No wake-up alarm: it would ring while you're still at an earlier shift, or the time has passed.")
                }
            }
            
            if let overlapping {
                Section {
                    Label(
                        "Overlaps with \(overlapping.workplace.name), \(overlapping.start.shortDayText) \(overlapping.timeRangeText).",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.footnote)
                }
            }

            // 다른 근무의 알람이 조용히 사라지지 않게 미리 알려주기
            if !shiftsLosingAlarm.isEmpty {
                Section {
                    ForEach(shiftsLosingAlarm) { other in
                        Label(
                            "Saving this skips the wake-up alarm for \(other.workplace.name), \(other.start.shortDayText) \(other.start.shortTimeText). You'll still be at work or just finished then.",
                            systemImage: "alarm.waves.left.and.right"
                        )
                        .font(.footnote)
                    }
                }
            }

            if isEditing {
                Section {
                    Button("Delete Shift", role: .destructive) {
                        isConfirmingDelete = true
                    }
                }
            }
        }
        // 시작을 바꾸면 종료도 같은 길이만큼 따라 움직여요. 종료를 직접 바꾸면 그 길이를 기억해요
        // (3시간은 처음 기본값일 뿐: 1시간으로 줄이면 그 뒤로도 1시간을 지켜요)
        .onChange(of: startTime) { _, newStart in
            endTime = newStart.addingTimeInterval(lengthToKeep)
        }
        .onChange(of: endTime) { _, _ in
            lengthToKeep = endDate.timeIntervalSince(startDate)
        }
        .navigationTitle(isEditing ? "Edit Shift" : "Add Shift")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isShowingWorkplaceDialog)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(!canSave)
            }
        }
        .onAppear {
            if workplaceID == nil, store.workplaces.count == 1 {
                workplaceID = store.workplaces[0].id
            }
        }
        // 튜토리얼 말풍선 (직접 입력 단계)
        .tutorialOverlay(tutorial, showing: [.manualEntry], isHidden: isShowingWorkplaceDialog)
        .overlay {
            if isShowingNewWorkplace {
                WorkplaceDialog(
                    addingWithWage: "Add New Workplace",
                    saveTitle: "Save Workplace",
                    onSave: { name, nameOnSchedule, closingMinutes, wageCents in
                        var workplace = store.addWorkplace(name: name, nameOnSchedule: nameOnSchedule)
                        if closingMinutes != nil || wageCents != nil {
                            workplace.closingMinutes = closingMinutes
                            // 첫 시급: 이 근무 날짜와 오늘 중 더 이른 날부터 (지난 근무도 수입에 계산)
                            if let wageCents {
                                workplace.setFirstWage(cents: wageCents, startsOn: min(day, .now))
                            }
                            store.updateWorkplace(workplace)
                        }
                        workplaceID = workplace.id
                        withAnimation { isShowingNewWorkplace = false }
                    },
                    onClose: {
                        withAnimation { isShowingNewWorkplace = false }
                    }
                )
                .transition(.opacity)
            } else if isEditingWorkplace, let workplace = editableWorkplace {
                WorkplaceDialog(
                    title: "Edit Workplace",
                    saveTitle: "Save Changes",
                    initialName: workplace.name,
                    initialNameOnSchedule: workplace.nameOnSchedule,
                    initialClosingMinutes: workplace.closingMinutes,
                    onSave: { name, nameOnSchedule, closingMinutes in
                        if var latest = store.workplaces.first(where: { $0.id == workplace.id }) {
                            latest.name = name
                            latest.nameOnSchedule = nameOnSchedule
                            latest.closingMinutes = closingMinutes
                            store.updateWorkplace(latest)
                        }
                        withAnimation { isEditingWorkplace = false }
                    },
                    onClose: {
                        withAnimation { isEditingWorkplace = false }
                    }
                )
                .transition(.opacity)
            }
        }
        .alert("Delete this shift?", isPresented: $isConfirmingDelete) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                if let original = originalShift {
                    store.deleteShift(original.id)   // 알람·리마인더는 ShiftStore가 자동으로 다시 맞춤
                }
                finish()
            }
        } message: {
            Text("Its wake-up alarm and reminders will be removed too.")
        }
        .alert("This shift already exists", isPresented: $isShowingDuplicateAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("You already have a shift at this workplace with the same start and end time.")
        }
    }
    
    // MARK: - 저장
    
    private func save() {
        guard let workplace = selectedWorkplace else { return }
        
        switch mode {
        case .add:
            let shift = Shift(workplace: workplace, start: startDate, end: endDate,
                              wakeUpAlarmOff: !isWakeUpAlarmOn, remindersOff: !areRemindersOn)
            if store.addShifts([shift]) == 0 {       // 0개 추가 = 이미 있는 근무
                isShowingDuplicateAlert = true
                return
            }
        case .edit(let original):
            var updated = original
            updated.workplace = workplace
            updated.start = startDate
            updated.end = endDate
            updated.wakeUpAlarmOff = !isWakeUpAlarmOn
            updated.remindersOff = !areRemindersOn
            if store.isDuplicate(updated) {
                isShowingDuplicateAlert = true
                return
            }
            store.updateShift(updated)
        }
        // 알람·리마인더는 저장소(ShiftStore)가 저장할 때마다 다시 맞춰요
        tutorial.advance(from: .manualEntry, to: .shiftsAdded)
        finish()
    }
    
    private func finish() {
        if let onFinish {
            onFinish()
        } else {
            dismiss()
        }
    }
}

#Preview("Add") {
    NavigationStack {
        ShiftFormView(mode: .add(.now))
    }
    .environmentObject(ShiftStore.sample)
    .environmentObject(TutorialController())
}

#Preview("Edit") {
    NavigationStack {
        ShiftFormView(mode: .edit(SampleData.shifts[0]))
    }
    .environmentObject(ShiftStore.sample)
    .environmentObject(TutorialController())
}
