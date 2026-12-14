import SwiftUI

struct ReviewScheduleView: View {
    let image: UIImage
    let schedule: RecognizedSchedule
    let onFinish: () -> Void
    
    @EnvironmentObject private var store: ShiftStore
    @EnvironmentObject private var tutorial: TutorialController
    @State private var result: ExtractionResult
    @State private var selectedWorkplaceID: UUID?
    
    // 이름 선택
    @State private var confirmedLabel: String?
    @State private var requiresNameChoice = false
    @State private var isPickingName = false
    @State private var isTypingName = false
    @State private var typedName = ""
    
    // 고친 내용 보호
    @State private var hasEdits = false               // 근무나 주를 손으로 고쳤는지
    @State private var pendingChange: PendingChange?  // 확인창에서 기다리는 변경
    
    // 마감(CL) 근무
    @State private var closingFilledIDs: Set<ExtractedShift.ID> = []   // 마감 시간으로 자동 채운 근무
    @State private var isEditingClosingTime = false
    
    @State private var isShowingFullImage = false
    @State private var editorTarget: ShiftEditorTarget?
    @State private var isShowingNewWorkplace = false
    @State private var isEditingWorkplace = false
    @State private var isShowingWeekPicker = false
    @State private var isConfirmingReplace = false     // 이미 저장된 이번 주 근무를 바꿀지 확인
    
    @Environment(\.dismiss) private var dismiss
    
    /// - initialResult: 이미 구한 첫 결과 (Add Schedule에서 넘겨줌).
    ///   SwiftUI는 화면을 다시 그릴 때마다 init을 부르기 때문에, 없을 때만 파서를 돌려요.
    init(
        image: UIImage,
        schedule: RecognizedSchedule,
        initialResult: ExtractionResult? = nil,
        onFinish: @escaping () -> Void = { }
    ) {
        self.image = image
        self.schedule = schedule
        self.onFinish = onFinish
        _result = State(initialValue: initialResult ?? schedule.extract([]))
    }
    
    private struct RecognitionKey: Hashable {
        let workplaceID: UUID?
        let label: String?
    }
    
    /// 인식을 다시 실행하게 만드는 변경
    private enum PendingChange {
        case workplace(UUID?)
        case name(String)
    }
    
    // MARK: 계산 값
    
    private var selectedWorkplace: Workplace? {
        store.workplaces.first { $0.id == selectedWorkplaceID }
    }
    
    /// 직장 추가·수정 창이 떠 있는지
    private var isShowingWorkplaceDialog: Bool {
        isShowingNewWorkplace || isEditingWorkplace
    }
    
    /// 직장 드롭다운용: 바꾸기 전에 확인을 거침
    private var workplaceSelection: Binding<UUID?> {
        Binding(
            get: { selectedWorkplaceID },
            set: { newID in requestChange(.workplace(newID)) }
        )
    }
    
    private var scheduleRange: DateInterval? {
        let starts = result.shifts.map(\.start)
        guard let first = starts.min() ?? result.weekStart else { return nil }
        let last = starts.max() ?? first
        return DateInterval(
            start: CalendarMath.week(containing: first).start,
            end: CalendarMath.week(containing: last).end
        )
    }
    
    /// 진짜 이름 (OCR 표기가 직장의 Employee name과 다르지만 비슷할 때만). 예: "Jiwoa" → "Jiwoo"
    private var preferredName: String? {
        guard let label = result.matchedName,
              let name = selectedWorkplace?.nameOnSchedule, !name.isEmpty,
              label.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame,
              NameMatching.score(label: label, against: [name]) >= NameMatching.threshold
        else { return nil }
        return name
    }
    
    /// 끝나는 시각이 아직 비어 있는 CL 근무 수
    private var openCloseCount: Int {
        result.shifts.filter { $0.end == nil }.count
    }
    
    private var saveBlocker: String? {
        if selectedWorkplace == nil { return "Choose a workplace to continue." }
        if requiresNameChoice { return "Tap your name on the schedule to continue." }
        // 이름이 비슷하기만 하면(동료일 수도 있음) 확인 전에는 저장 불가: 남의 근무로 알람이 맞춰지면 안 돼요
        if result.matchedName != nil, result.isNameAmbiguous { return "Confirm your name above to continue." }
        if result.shifts.isEmpty { return "Add at least one shift." }
        if openCloseCount > 0 {
            return "Set a closing time for shifts marked “Close”."
        }
        return nil
    }
    
    // MARK: 화면
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Review Schedule")
                    .font(AppFont.montserrat(28, .bold, relativeTo: .largeTitle))
                    .padding(.top, 8)
                
                SchedulePreview(image: image)
                    .padding(.top, 20)
                
                HStack {
                    Button {
                        isShowingFullImage = true
                    } label: {
                        Label("View full image", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Label("Change photo", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .font(AppFont.montserrat(12, .medium, relativeTo: .footnote))
                .buttonStyle(.plain)
                .padding(.top, 10)
                
                Label("Suggested details", systemImage: "sparkles")
                    .font(AppFont.montserrat(12, relativeTo: .footnote))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
                    .padding(.top, 28)
                
                // 1. Workplace (튜토리얼에서 따로 강조)
                VStack(alignment: .leading, spacing: 0) {
                    FieldLabel("WORKPLACE")
                    WorkplacePicker(
                        workplaces: store.workplaces,
                        selectedID: workplaceSelection,
                        onNewWorkplace: {
                            withAnimation { isShowingNewWorkplace = true }
                        }
                    )
                    .padding(.top, 8)
                    
                    // 잘못 만들었을 때 바로 고치기 + Settings 안내
                    HStack(alignment: .firstTextBaseline) {
                        Text("Manage workplaces anytime in Settings.")
                            .font(AppFont.montserrat(11, relativeTo: .caption))
                            .foregroundStyle(AppColor.primary.opacity(0.6))
                        Spacer()
                        if selectedWorkplace != nil {
                            Button("Edit") {
                                withAnimation { isEditingWorkplace = true }
                            }
                            .font(AppFont.montserrat(12, .medium, relativeTo: .footnote))
                            .underline()
                            .buttonStyle(.plain)
                            .accessibilityLabel("Edit workplace")
                        }
                    }
                    .padding(.top, 8)
                }
                .tutorialTarget(.reviewWorkplace)
                .padding(.top, 12)
                
                // 2. We'll look for (튜토리얼에서 따로 강조)
                VStack(alignment: .leading, spacing: 0) {
                    FieldLabel("We'll look for")
                    NameMatchSection(
                        result: result,
                        requiresChoice: requiresNameChoice,
                        preferredName: preferredName,
                        isPicking: $isPickingName,
                        onPick: { label in requestChange(.name(label)) },
                        onTypeName: {
                            typedName = ""
                            isTypingName = true
                        }
                    )
                    .padding(.top, 8)
                }
                .tutorialTarget(.reviewName)
                .padding(.top, 24)
                
                // 3. Schedule Week
                if let range = scheduleRange {
                    HStack(alignment: .firstTextBaseline) {
                        FieldLabel("Schedule Week")
                        Spacer()
                        Label("Please confirm the dates.", systemImage: "info.circle")
                            .font(AppFont.montserrat(11, relativeTo: .caption))
                            .foregroundStyle(AppColor.primary.opacity(0.7))
                    }
                    .padding(.top, 24)
                    
                    ScheduleWeekField(range: range) {
                        isShowingWeekPicker = true
                    }
                    .padding(.top, 8)
                }
                
                // 4. Extracted shifts (이름을 고르기 전에는 숨김)
                VStack(alignment: .leading, spacing: 0) {
                    if requiresNameChoice {
                        Text("Extracted shifts")
                            .font(AppFont.montserrat(20, .bold, relativeTo: .title3))
                        ReviewNote(text: "Choose your name above to see your shifts.")
                            .padding(.top, 8)
                    } else {
                        ScanQualityNotes(image: image, result: result)
                        closingTimeSection
                        
                        ExtractedShiftsSection(
                            shifts: result.shifts,
                            onEdit: { shift in editorTarget = .existing(shift) },
                            onAdd: { editorTarget = .new(makeNewShift()) }
                        )
                        .padding(.top, 28)
                    }
                }
                .tutorialTarget(.reviewShifts)
                .padding(.top, requiresNameChoice ? 28 : 0)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let saveBlocker {
                    Text(saveBlocker)
                        .font(AppFont.montserrat(12, relativeTo: .footnote))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
                PrimaryButton(title: "Add my shifts", minHeight: 52) {
                    saveShifts()
                }
                .disabled(saveBlocker != nil)
                .tutorialTarget(.reviewSaveButton)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .background(AppColor.background)
        }
        .foregroundStyle(AppColor.primary)
        .background(AppColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isShowingWorkplaceDialog)
        .toolbar(.hidden, for: .tabBar)
        // 튜토리얼 말풍선 (직장 추가·수정 창이 떠 있으면 숨김)
        .tutorialOverlay(tutorial, showing: [.reviewWorkplace, .reviewName, .reviewShifts, .reviewSave],
                         isHidden: isShowingWorkplaceDialog) { step in
            switch step {
            case .reviewWorkplace: tutorial.advance(from: .reviewWorkplace, to: .reviewName)
            case .reviewName:      tutorial.advance(from: .reviewName, to: .reviewShifts)
            case .reviewShifts:    tutorial.advance(from: .reviewShifts, to: .reviewSave)
            default: break
            }
        }
                         .overlay {
                             if isShowingNewWorkplace {
                                 WorkplaceDialog(
                                    addingWithWage: "Add New Workplace",
                                    saveTitle: "Save Workplace",
                                    initialNameOnSchedule: confirmedLabel ?? result.matchedName
                                        ?? UserDefaults.standard.string(forKey: AppStorageKey.userName) ?? "",
                                    onSave: { name, nameOnSchedule, closingMinutes, wageCents in
                                        var workplace = store.addWorkplace(name: name, nameOnSchedule: nameOnSchedule)
                                        if closingMinutes != nil || wageCents != nil {
                                            workplace.closingMinutes = closingMinutes
                                            // 첫 시급: 이 스케줄의 가장 이른 근무와 오늘 중 더 이른 날부터 (지난 근무도 수입에 계산)
                                            if let wageCents {
                                                let earliest = result.shifts.map(\.start).min() ?? .now
                                                workplace.setFirstWage(cents: wageCents, startsOn: min(earliest, .now))
                                            }
                                            store.updateWorkplace(workplace)
                                        }
                                        withAnimation { isShowingNewWorkplace = false }
                                        requestChange(.workplace(workplace.id))
                                    },
                                    onClose: {
                                        withAnimation { isShowingNewWorkplace = false }
                                    }
                                 )
                                 .transition(.opacity)
                             } else if isEditingWorkplace, let workplace = selectedWorkplace {
                                 WorkplaceDialog(
                                    title: "Edit Workplace",
                                    saveTitle: "Save Changes",
                                    initialName: workplace.name,
                                    initialNameOnSchedule: workplace.nameOnSchedule,
                                    initialClosingMinutes: workplace.closingMinutes,
                                    onSave: { name, nameOnSchedule, closingMinutes in
                                        editWorkplace(workplace.id, name: name, nameOnSchedule: nameOnSchedule,
                                                      closingMinutes: closingMinutes)
                                    },
                                    onClose: {
                                        withAnimation { isEditingWorkplace = false }
                                    }
                                 )
                                 .transition(.opacity)
                             }
                         }
                         .onAppear {
                             if selectedWorkplaceID == nil, store.workplaces.count == 1 {
                                 selectedWorkplaceID = store.workplaces[0].id
                             }
                         }
                         .task(id: RecognitionKey(workplaceID: selectedWorkplaceID, label: confirmedLabel)) {
                             runRecognition()
                         }
        // 고친 내용이 사라지기 전 확인
                         .alert(
                            "Discard your changes?",
                            isPresented: Binding(
                                get: { pendingChange != nil },
                                set: { if !$0 { pendingChange = nil } }
                            ),
                            presenting: pendingChange
                         ) { change in
                             Button("Cancel", role: .cancel) { }
                             Button("Continue", role: .destructive) { apply(change) }
                         } message: { _ in
                             Text("Changing the workplace or name will find your shifts again. Changes you've made to the shifts or schedule week will be lost.")
                         }
                         .alert("Your name on the schedule", isPresented: $isTypingName) {
                             TextField("e.g. Park, J.", text: $typedName)
                             Button("Search") {
                                 let name = typedName.trimmingCharacters(in: .whitespacesAndNewlines)
                                 if !name.isEmpty { requestChange(.name(name)) }
                             }
                             Button("Cancel", role: .cancel) { }
                         } message: {
                             Text("Type your name the way it's written on this schedule.")
                         }
                         .fullScreenCover(isPresented: $isShowingFullImage) {
                             FullImageView(image: image)
                         }
                         .sheet(item: $editorTarget) { target in
                             switch target {
                             case .existing(let shift):
                                 ExtractedShiftEditor(
                                    shift: shift,
                                    isNew: false,
                                    onSave: { updated in save(updated) },
                                    onDelete: { delete(shift) }
                                 )
                             case .new(let shift):
                                 ExtractedShiftEditor(
                                    shift: shift,
                                    isNew: true,
                                    onSave: { added in save(added) }
                                 )
                             }
                         }
                         .sheet(isPresented: $isShowingWeekPicker) {
                             ScheduleWeekSheet(weekStart: scheduleRange?.start ?? .now) { date in
                                 moveSchedule(toWeekContaining: date)
                             }
                         }
                         // 같은 직장·같은 주를 다시 올렸으면: 바꾸기(추천) / 둘 다 두기
                         .alert("Replace saved shifts?", isPresented: $isConfirmingReplace) {
                             Button("Replace") { commitShifts(replacing: true) }
                             Button("Keep both") { commitShifts(replacing: false) }
                             Button("Cancel", role: .cancel) { }
                         } message: {
                             Text(replaceMessage)
                         }
    }
    
    // MARK: - 마감 시간 카드 / 안내
    
    @ViewBuilder
    private var closingTimeSection: some View {
        if let workplace = selectedWorkplace {
            if openCloseCount > 0 || isEditingClosingTime {
                // 마감 시간을 모르거나, Change를 눌렀을 때
                ClosingTimeCard(
                    workplaceName: workplace.name,
                    closeShiftCount: openCloseCount + closingFilledIDs.count,
                    initialMinutes: workplace.closingMinutes,
                    onSave: { minutes in setClosingTime(minutes) }
                )
                .padding(.top, 28)
            } else if !closingFilledIDs.isEmpty, let minutes = workplace.closingMinutes {
                // 저장된 마감 시간으로 자동 채웠을 때
                VStack(alignment: .leading, spacing: 6) {
                    ReviewNote(text: "Shifts marked “Close” end at \(ClosingTime.text(minutes)), \(workplace.name)'s closing time.")
                    Button("Change closing time") {
                        isEditingClosingTime = true
                    }
                    .font(AppFont.montserrat(12, .medium, relativeTo: .footnote))
                    .underline()
                    .buttonStyle(.plain)
                }
                .padding(.top, 28)
            }
        }
    }
    
    // MARK: - 직장·이름 변경 (고친 내용이 있으면 먼저 확인)
    
    private func requestChange(_ change: PendingChange) {
        if hasEdits {
            pendingChange = change      // 확인창 띄우기
        } else {
            apply(change)
        }
    }
    
    private func apply(_ change: PendingChange) {
        switch change {
        case .workplace(let id):
            selectedWorkplaceID = id
        case .name(let label):
            confirmedLabel = label
            isPickingName = false
        }
    }
    
    /// Edit Workplace 창에서 저장: 직장 정보 고치기 (마감 시간이 바뀌면 CL 근무도 다시 채움)
    private func editWorkplace(_ id: UUID, name: String, nameOnSchedule: String, closingMinutes: Int?) {
        guard var latest = store.workplaces.first(where: { $0.id == id }) else { return }
        let closingChanged = latest.closingMinutes != closingMinutes
        latest.name = name
        latest.nameOnSchedule = nameOnSchedule
        latest.closingMinutes = closingMinutes
        store.updateWorkplace(latest)
        withAnimation { isEditingWorkplace = false }
        
        if closingChanged, let closingMinutes {
            setClosingTime(closingMinutes)
        } else if closingChanged {
            // 마감 시간을 지움 → 그 시간으로 채웠던 CL 근무는 다시 "끝나는 시간 필요" 상태로
            for index in result.shifts.indices where closingFilledIDs.contains(result.shifts[index].id) {
                result.shifts[index].end = nil
            }
            closingFilledIDs = []
        }
    }
    
    // MARK: - 이름으로 찾기
    
    private func runRecognition() {
        hasEdits = false   // 결과를 새로 만들면 고친 내용은 초기화됨
        isEditingClosingTime = false
        matchShifts()
        applyClosingTime()
    }
    
    private func matchShifts() {
        // 1) 사용자가 직접 고른 이름
        if let confirmedLabel {
            result = schedule.extract([confirmedLabel])
            requiresNameChoice = false
            return
        }
        
        // 2) 직장을 안 골랐으면: 근무표 속 이름이 어느 직장에서 기억한 이름과 맞는지 확인
        //    맞는 직장이 딱 하나일 때만 자동 선택. 여러 직장에서 같은 이름을 쓰면(흔함) 근무는 찾되 직장은 사용자가 고르게
        //    (잘못 고르면 그 직장의 마감 시간이 CL 근무에 들어가요)
        if selectedWorkplace == nil {
            let matches = store.workplaces
                .filter { !$0.aliases.isEmpty }
                .map { (workplace: $0, found: schedule.extract($0.aliases)) }
                .filter { $0.found.matchedName != nil && !$0.found.isNameAmbiguous }
            if let first = matches.first {
                if matches.count == 1 {
                    selectedWorkplaceID = first.workplace.id
                }
                result = first.found
                requiresNameChoice = false
                return
            }
        }
        
        // 3) 고른 직장에서 기억한 이름으로 자동 매칭
        if let aliases = selectedWorkplace?.aliases, !aliases.isEmpty {
            let found = schedule.extract(aliases)
            if found.matchedName != nil, !found.isNameAmbiguous {
                result = found
                requiresNameChoice = false
                return
            }
        }
        
        // 4) 처음 보는 근무표: 기본 이름으로 추천만 하고, 사용자가 직접 고르게 함
        result = schedule.extract(store.suggestionNames(for: selectedWorkplace))
        requiresNameChoice = !result.nameCandidates.isEmpty
    }
    
    // MARK: - 마감 시간
    
    /// 저장된 마감 시간으로 CL 근무의 끝나는 시각 채우기
    private func applyClosingTime() {
        closingFilledIDs = []
        guard let workplace = selectedWorkplace, workplace.closingMinutes != nil else { return }
        for index in result.shifts.indices where result.shifts[index].end == nil {
            result.shifts[index].end = workplace.closingDate(after: result.shifts[index].start)
            closingFilledIDs.insert(result.shifts[index].id)
        }
    }
    
    /// 카드에서 마감 시간을 고름 → 직장에 저장 + CL 근무 모두 채우기
    private func setClosingTime(_ minutes: Int) {
        guard var workplace = selectedWorkplace else { return }
        workplace.closingMinutes = minutes
        store.updateWorkplace(workplace)
        isEditingClosingTime = false
        
        for index in result.shifts.indices
        where result.shifts[index].end == nil || closingFilledIDs.contains(result.shifts[index].id) {
            result.shifts[index].end = workplace.closingDate(after: result.shifts[index].start)
            closingFilledIDs.insert(result.shifts[index].id)
        }
    }
    
    // MARK: - 목록 변경
    
    private func save(_ shift: ExtractedShift) {
        if let index = result.shifts.firstIndex(where: { $0.id == shift.id }) {
            result.shifts[index] = shift
        } else {
            result.shifts.append(shift)
        }
        result.shifts.sort { $0.start < $1.start }
        closingFilledIDs.remove(shift.id)   // 직접 고친 근무는 마감 시간으로 덮어쓰지 않음
        hasEdits = true
    }
    
    private func delete(_ shift: ExtractedShift) {
        result.shifts.removeAll { $0.id == shift.id }
        closingFilledIDs.remove(shift.id)
        hasEdits = true
    }
    
    private func makeNewShift() -> ExtractedShift {
        let calendar = Calendar.current
        let baseDay: Date
        if let last = result.shifts.last {
            baseDay = calendar.date(byAdding: .day, value: 1, to: last.start) ?? last.start
        } else {
            baseDay = result.weekStart ?? .now
        }
        let start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: baseDay) ?? baseDay
        return ExtractedShift(start: start, end: start.addingTimeInterval(ShiftDefaults.length))
    }
    
    private func moveSchedule(toWeekContaining date: Date) {
        guard let range = scheduleRange else { return }
        let calendar = Calendar.current
        let newWeekStart = CalendarMath.week(containing: date).start
        let dayOffset = calendar.dateComponents([.day], from: range.start, to: newWeekStart).day ?? 0
        guard dayOffset != 0 else { return }
        
        for index in result.shifts.indices {
            let shift = result.shifts[index]
            result.shifts[index].start = calendar.date(byAdding: .day, value: dayOffset, to: shift.start) ?? shift.start
            if let end = shift.end {
                result.shifts[index].end = calendar.date(byAdding: .day, value: dayOffset, to: end) ?? end
            }
        }
        if let weekStart = result.weekStart {
            result.weekStart = calendar.date(byAdding: .day, value: dayOffset, to: weekStart)
        }
        result.datesAssumed = false
        hasEdits = true
    }
    
    // MARK: - 저장
    
    /// 이 근무표의 주에 이미 저장된, 같은 직장 근무들
    private var savedShiftsInRange: [Shift] {
        guard let workplace = selectedWorkplace, let range = scheduleRange else { return [] }
        return store.savedShifts(of: workplace.id, startingIn: range)
    }
    
    private var replaceMessage: String {
        let count = savedShiftsInRange.count
        let name = selectedWorkplace?.name ?? "this workplace"
        let week = scheduleRange.map { TextFormat.weekRange($0) } ?? "this week"
        return "You already have \(TextFormat.shiftCount(count)) at \(name) for \(week). "
            + "Replace them with this schedule? Shifts that aren't on the new schedule will be removed."
    }
    
    private func saveShifts() {
        // 같은 직장·같은 주를 다시 올렸으면 먼저 물어봐요 (안 그러면 시간이 조금 바뀐 근무와 알람이 두 개가 돼요)
        if !savedShiftsInRange.isEmpty {
            isConfirmingReplace = true
            return
        }
        commitShifts(replacing: false)
    }
    
    private func commitShifts(replacing: Bool) {
        guard let chosen = selectedWorkplace else { return }
        
        if let label = confirmedLabel ?? result.matchedName {
            store.addAlias(label, to: chosen.id)
        }
        let workplace = selectedWorkplace ?? chosen
        
        let newShifts = result.shifts.compactMap { extracted -> Shift? in
            guard let end = extracted.end else { return nil }
            return Shift(workplace: workplace, start: extracted.start, end: end)
        }
        if replacing, let range = scheduleRange {
            store.replaceShifts(of: workplace.id, in: range, with: newShifts)
        } else {
            store.addShifts(newShifts)
        }
        tutorial.advance(fromAny: [.reviewWorkplace, .reviewName, .reviewShifts, .reviewSave], to: .shiftsAdded)
        onFinish()
    }
}

#Preview("Café A — pick a name") {
    NavigationStack {
        ReviewScheduleView(image: UIImage(systemName: "tablecells")!, schedule: SampleSchedules.cafeA)
    }
    .environmentObject(ShiftStore.sample)
    .environmentObject(TutorialController())
}

#Preview("Restaurant B — overnight") {
    NavigationStack {
        ReviewScheduleView(image: UIImage(systemName: "tablecells")!, schedule: SampleSchedules.restaurantB)
    }
    .environmentObject(ShiftStore.sample)
    .environmentObject(TutorialController())
}
