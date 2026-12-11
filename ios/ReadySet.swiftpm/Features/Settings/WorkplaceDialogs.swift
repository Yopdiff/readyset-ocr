import SwiftUI

// MARK: - 화면 가운데 카드 창의 공통 틀 (뒤 어둡게 + 흰 카드)
struct ModalCard<Content: View>: View {
    let onClose: () -> Void
    @ViewBuilder let content: Content
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture { onClose() }
            
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .foregroundStyle(AppColor.primary)
            .padding(24)
            .background(AppColor.background, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 24)
            .accessibilityAddTraits(.isModal)
        }
    }
}

// MARK: - 창 제목 + X 버튼
struct DialogHeader: View {
    let title: String
    var message: String? = nil
    let onClose: () -> Void
    
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(AppFont.montserrat(18, .bold, relativeTo: .title3))
                if let message {
                    Text(message)
                        .font(AppFont.montserrat(12, relativeTo: .footnote))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }
}

// MARK: - 직장 추가·수정 창
struct WorkplaceDialog: View {
    let title: String
    let saveTitle: String
    /// 저장: 이름, 근무표 이름, 마감 시간, 시급(센트, 입력 안 하면 nil)
    private let onSave: (_ name: String, _ nameOnSchedule: String, _ closingMinutes: Int?, _ wageCents: Int?) -> Void
    private let showsWageField: Bool   // 직장 추가 창(Settings)에서만 시급 칸을 보여 줘요
    let onClose: () -> Void
    
    private let initialName: String
    private let initialNameOnSchedule: String
    private let initialClosingMinutes: Int?
    @State private var name: String
    @State private var nameOnSchedule: String
    @State private var hasClosingTime: Bool
    @State private var closingTime: Date
    @State private var wageText = ""
    @FocusState private var focusedField: Field?
    
    private enum Field { case name, nameOnSchedule }
    
    init(
        title: String,
        saveTitle: String,
        initialName: String = "",
        initialNameOnSchedule: String = "",
        initialClosingMinutes: Int? = nil,
        onSave: @escaping (_ name: String, _ nameOnSchedule: String, _ closingMinutes: Int?) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.init(title: title, saveTitle: saveTitle,
                  initialName: initialName, initialNameOnSchedule: initialNameOnSchedule,
                  initialClosingMinutes: initialClosingMinutes, showsWageField: false,
                  onSave: { name, nameOnSchedule, closing, _ in onSave(name, nameOnSchedule, closing) },
                  onClose: onClose)
    }

    /// 시급 칸이 있는 직장 추가 창 (Settings > Manage workplaces, 근무 추가, 스케줄 리뷰)
    init(
        addingWithWage title: String,
        saveTitle: String,
        initialNameOnSchedule: String = "",
        onSave: @escaping (_ name: String, _ nameOnSchedule: String, _ closingMinutes: Int?, _ wageCents: Int?) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.init(title: title, saveTitle: saveTitle,
                  initialName: "", initialNameOnSchedule: initialNameOnSchedule, initialClosingMinutes: nil,
                  showsWageField: true, onSave: onSave, onClose: onClose)
    }

    private init(
        title: String,
        saveTitle: String,
        initialName: String,
        initialNameOnSchedule: String,
        initialClosingMinutes: Int?,
        showsWageField: Bool,
        onSave: @escaping (_ name: String, _ nameOnSchedule: String, _ closingMinutes: Int?, _ wageCents: Int?) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.title = title
        self.saveTitle = saveTitle
        self.onSave = onSave
        self.showsWageField = showsWageField
        self.onClose = onClose
        self.initialName = initialName
        self.initialNameOnSchedule = initialNameOnSchedule
        self.initialClosingMinutes = initialClosingMinutes
        _name = State(initialValue: initialName)
        _nameOnSchedule = State(initialValue: initialNameOnSchedule)
        _hasClosingTime = State(initialValue: initialClosingMinutes != nil)
        let minutes = initialClosingMinutes ?? 22 * 60     // 처음 정할 때는 오후 10시로 제안
        _closingTime = State(initialValue: Calendar.current.date(
            bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now)
    }
    
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedNameOnSchedule: String { nameOnSchedule.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var closingMinutes: Int? { hasClosingTime ? ClosingTime.minutes(from: closingTime) : nil }
    /// 시급: 비어 있으면 nil (입력 안 함)
    private var wageCents: Int? { WorkplacePayView.cents(from: wageText) }
    private var isWageValid: Bool { wageText.trimmingCharacters(in: .whitespaces).isEmpty || wageCents != nil }
    
    /// 두 칸 모두 채워져 있고, 처음 값에서 바뀐 게 있어야 저장 가능 (시급을 넣었다면 올바른 금액이어야 함)
    private var canSave: Bool {
        !trimmedName.isEmpty && !trimmedNameOnSchedule.isEmpty && isWageValid
        && (trimmedName != initialName
            || trimmedNameOnSchedule != initialNameOnSchedule
            || closingMinutes != initialClosingMinutes)
    }
    
    var body: some View {
        ModalCard(onClose: onClose) {
            DialogHeader(title: title, onClose: onClose)
            
            FieldLabel("WORKPLACE NAME")
                .padding(.top, 24)
            TextField("e.g. Bakery C", text: $name)
                .font(AppFont.montserrat(15, relativeTo: .body))
                .textInputAutocapitalization(.words)
                .focused($focusedField, equals: .name)
                .submitLabel(.next)
                .onSubmit { focusedField = .nameOnSchedule }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .cardStyle()
                .padding(.top, 8)
            
            FieldLabel("YOUR NAME ON THE SCHEDULE")
                .padding(.top, 20)
            TextField("e.g. Hongwoo", text: $nameOnSchedule)
                .font(AppFont.montserrat(15, relativeTo: .body))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .nameOnSchedule)
                .submitLabel(.done)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .cardStyle()
                .padding(.top, 8)
            
            FieldLabel("CLOSING TIME (OPTIONAL)")
                .padding(.top, 20)
            closingTimeRow
                .padding(.top, 8)
            Text("Used for shifts marked “CL” or “Close”.")
                .font(AppFont.montserrat(11, relativeTo: .caption))
                .foregroundStyle(AppColor.primary.opacity(0.6))
                .padding(.top, 6)
            
            if showsWageField {
                FieldLabel("HOURLY WAGE (OPTIONAL)")
                    .padding(.top, 20)
                HStack(spacing: 6) {
                    Text("$")
                    TextField("0.00", text: $wageText)
                        .keyboardType(.decimalPad)
                    Text("/hr")
                        .foregroundStyle(AppColor.primary.opacity(0.6))
                }
                .font(AppFont.montserrat(15, relativeTo: .body))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .cardStyle()
                .padding(.top, 8)
                Text(isWageValid
                     ? "Used to estimate your earnings. You can change it later in Pay & breaks."
                     : "Enter an amount between $0.01 and $999.99.")
                    .font(AppFont.montserrat(11, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.6))
                    .padding(.top, 6)
            }
            
            PrimaryButton(title: saveTitle, minHeight: 48) {
                onSave(trimmedName, trimmedNameOnSchedule, closingMinutes, showsWageField ? wageCents : nil)
            }
            .disabled(!canSave)
            .padding(.top, 24)
        }
        .onAppear {
            if initialName.isEmpty { focusedField = .name }   // 추가할 때만 첫 칸에 커서
        }
    }
    
    /// 마감 시간: 없으면 "Set" 버튼, 있으면 시간 선택기 + Remove
    @ViewBuilder
    private var closingTimeRow: some View {
        if hasClosingTime {
            HStack {
                DatePicker("Closing time", selection: $closingTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                Spacer()
                Button("Remove") {
                    hasClosingTime = false
                }
                .font(AppFont.montserrat(13, .medium, relativeTo: .subheadline))
                .underline()
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .cardStyle()
        } else {
            Button {
                hasClosingTime = true
            } label: {
                HStack {
                    Text("Not set")
                        .foregroundStyle(AppColor.primary.opacity(0.6))
                    Spacer()
                    Text("Set closing time")
                        .underline()
                }
                .font(AppFont.montserrat(13, relativeTo: .subheadline))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .cardStyle()
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 직장 삭제 확인 창
struct DeleteWorkplaceDialog: View {
    let workplaceName: String
    var futureShiftCount = 0                        // 이 직장의 앞으로 근무 수
    let onDelete: () -> Void                        // 직장만 지우기 (근무는 남김)
    var onDeleteWithShifts: (() -> Void)? = nil     // 앞으로 근무와 그 알람까지 지우기
    let onClose: () -> Void
    
    private var message: String {
        if futureShiftCount > 0 {
            return "It has \(TextFormat.shiftCount(futureShiftCount)) coming up, with wake-up alarms. "
                + "Delete those shifts and their alarms too, or keep them? Past shifts stay either way."
        }
        return "This workplace will be removed from your saved workplaces. Shifts you've already added won't be deleted."
    }
    
    var body: some View {
        ModalCard(onClose: onClose) {
            DialogHeader(
                title: "Delete \(workplaceName)?",
                message: message,
                onClose: onClose
            )
            
            if futureShiftCount > 0, let onDeleteWithShifts {
                // 앞으로 근무가 있으면: 같이 지울지 고르게 (안 그러면 지운 직장의 알람이 계속 울려요)
                VStack(spacing: 10) {
                    PrimaryButton(title: "Delete workplace and shifts", minHeight: 48, action: onDeleteWithShifts)
                    secondaryButton("Keep shifts, delete workplace", action: onDelete)
                    secondaryButton("Cancel", action: onClose)
                }
                .padding(.top, 24)
            } else {
                HStack(spacing: 10) {
                    secondaryButton("Cancel", action: onClose)
                    PrimaryButton(title: "Delete", minHeight: 48, action: onDelete)
                }
                .padding(.top, 24)
            }
        }
    }
    
    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.montserrat(16, .semibold, relativeTo: .headline))
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
                .cardStyle()
        }
        .buttonStyle(.plain)
    }
}
