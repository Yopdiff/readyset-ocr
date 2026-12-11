import SwiftUI

// MARK: - Settings > Manage workplaces > Pay & breaks
// 직장마다 시급(바뀐 기록 포함)과 휴게 규칙을 정해요.
// 저장은 기존 store.updateWorkplace로 해요 (근무에도 바로 반영).

struct WorkplacePayView: View {
    let workplaceID: UUID
    @EnvironmentObject private var store: ShiftStore

    // 시급 입력 칸 (Add / Change를 눌렀을 때만 보여요)
    @State private var isEditingWage = false
    @State private var amountText = ""
    @State private var startsOn = Date.now
    @State private var wageToDelete: WageRate?

    /// 항상 저장소의 최신 정보를 써요
    private var workplace: Workplace? {
        store.workplaces.first { $0.id == workplaceID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let workplace {
                    content(workplace)
                } else {
                    Text("This workplace was removed.")
                        .font(AppFont.montserrat(14, relativeTo: .body))
                        .padding(.top, 24)
                }
            }
            .foregroundStyle(AppColor.primary)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(AppColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .confirmationDialog(
            "Delete this wage?",
            isPresented: Binding(get: { wageToDelete != nil }, set: { if !$0 { wageToDelete = nil } }),
            titleVisibility: .visible,
            presenting: wageToDelete
        ) { wage in
            Button("Delete \(Earnings.money(wage.cents)) /hr", role: .destructive) {
                update { workplace in workplace.wages.removeAll { $0.id == wage.id } }
            }
        } message: { _ in
            Text("Shifts from that date will use the wage before it.")
        }
    }

    @ViewBuilder
    private func content(_ workplace: Workplace) -> some View {
        Text("Pay & breaks")
            .font(AppFont.montserrat(28, .bold, relativeTo: .largeTitle))
            .padding(.top, 8)
        WorkplaceLabel(workplace: workplace, font: AppFont.montserrat(15, .medium, relativeTo: .body))
            .padding(.top, 4)

        wageSection(workplace)
            .padding(.top, 28)

        breakSection(workplace)
            .padding(.top, 32)

        SettingsNote(text: "Earnings are estimates before taxes and deductions.")
            .padding(.top, 24)
    }

    // MARK: 시급

    @ViewBuilder
    private func wageSection(_ workplace: Workplace) -> some View {
        let today = Calendar.current.startOfDay(for: .now)
        let current = workplace.wage(on: .now)
        let sorted = workplace.wages.sorted { $0.startsOn > $1.startsOn }
        let upcoming = sorted.filter { $0.startsOn > today }
        let past = sorted.filter { $0.startsOn <= today && $0.id != current?.id }

        sectionTitle("Hourly wage")

        // 현재 시급은 크게
        VStack(alignment: .leading, spacing: 4) {
            if let current {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Earnings.money(current.cents))
                        .font(AppFont.montserrat(34, .bold, relativeTo: .largeTitle))
                    Text("/hr")
                        .font(AppFont.montserrat(15, relativeTo: .body))
                }
                Text("Since \(current.startsOn.formatted(date: .abbreviated, time: .omitted))")
                    .font(AppFont.montserrat(12, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
            } else {
                Text("No hourly wage yet")
                    .font(AppFont.montserrat(16, .semibold, relativeTo: .headline))
                Text("Add one to see your earnings on Dashboard.")
                    .font(AppFont.montserrat(12, relativeTo: .caption))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
            }
        }
        .padding(.top, 12)

        if isEditingWage {
            wageEditor(workplace)
                .padding(.top, 16)
        } else {
            Button {
                startEditing(workplace)
            } label: {
                Text(workplace.wages.isEmpty ? "Add hourly wage" : "Change wage")
                    .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                    .cardStyle()
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
        }

        // 예정된 시급, 과거 시급은 아래에 작게
        if !upcoming.isEmpty {
            smallWageList(title: "Upcoming", wages: upcoming)
                .padding(.top, 20)
        }
        if !past.isEmpty {
            smallWageList(title: "Past wages", wages: past)
                .padding(.top, 20)
        }
    }

    private func smallWageList(title: String, wages: [WageRate]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(AppFont.montserrat(12, .semibold, relativeTo: .caption))
                .foregroundStyle(AppColor.primary.opacity(0.7))
            ForEach(wages) { wage in
                HStack {
                    Text("\(Earnings.money(wage.cents)) /hr · from \(wage.startsOn.formatted(date: .abbreviated, time: .omitted))")
                        .font(AppFont.montserrat(12, relativeTo: .caption))
                    Spacer()
                    Button {
                        wageToDelete = wage
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete \(Earnings.money(wage.cents)) per hour wage")
                }
            }
        }
    }

    private func wageEditor(_ workplace: Workplace) -> some View {
        let cents = Self.cents(from: amountText)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("$")
                    .font(AppFont.montserrat(20, .semibold, relativeTo: .title3))
                TextField("0.00", text: $amountText)
                    .keyboardType(.decimalPad)
                    .font(AppFont.montserrat(20, .semibold, relativeTo: .title3))
                Text("/hr")
                    .font(AppFont.montserrat(14, relativeTo: .body))
            }

            DatePicker("Starts on", selection: $startsOn, displayedComponents: .date)
                .font(AppFont.montserrat(14, relativeTo: .body))

            Text("Shifts that start on or after this date use this wage.")
                .font(AppFont.montserrat(11, relativeTo: .caption))
                .foregroundStyle(AppColor.primary.opacity(0.7))

            HStack(spacing: 12) {
                Button {
                    isEditingWage = false
                } label: {
                    Text("Cancel")
                        .font(AppFont.montserrat(14, .medium, relativeTo: .body))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                        .cardStyle()
                }

                Button {
                    if let cents { saveWage(cents: cents) }
                } label: {
                    Text("Save")
                        .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                        .foregroundStyle(AppColor.background)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(AppColor.primary.opacity(cents == nil ? 0.35 : 1),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }
                .disabled(cents == nil)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .cardStyle()
    }

    private func startEditing(_ workplace: Workplace) {
        amountText = ""
        // 첫 시급은 이 직장의 가장 이른 근무 날부터 적용 (이미 한 근무도 계산되도록). 근무가 없으면 오늘
        if workplace.wages.isEmpty {
            startsOn = store.shifts
                .filter { $0.workplace.id == workplace.id }
                .map(\.start)
                .min() ?? .now
        } else {
            startsOn = .now
        }
        isEditingWage = true
    }

    private func saveWage(cents: Int) {
        let day = Calendar.current.startOfDay(for: startsOn)
        update { workplace in
            // 같은 날짜에 이미 시급이 있으면 바꿔요 (중복 없음)
            workplace.wages.removeAll { Calendar.current.isDate($0.startsOn, inSameDayAs: day) }
            workplace.wages.append(WageRate(cents: cents, startsOn: day))
        }
        isEditingWage = false
    }

    /// "17.5" / "17,50" → 1750. 0보다 크고 $1,000 미만일 때만
    static func cents(from text: String) -> Int? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let amount = Decimal(string: cleaned), amount > 0, amount < 1000 else { return nil }
        var value = amount * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    // MARK: 휴게

    @ViewBuilder
    private func breakSection(_ workplace: Workplace) -> some View {
        let rule = workplace.breakRule

        sectionTitle("Break")

        VStack(alignment: .leading, spacing: 0) {
            Stepper(value: breakBinding(\.minutes), in: 0...120, step: 5) {
                settingLabel("Break length", rule.minutes == 0 ? "No break" : "\(rule.minutes) min")
            }
            .padding(16)

            if rule.minutes > 0 {
                Divider().padding(.horizontal, 16)
                Picker("Break pay", selection: breakBinding(\.isPaid)) {
                    Text("Unpaid").tag(false)
                    Text("Paid").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(16)

                Divider().padding(.horizontal, 16)
                Stepper(value: breakBinding(\.minShiftMinutes), in: 0...(12 * 60), step: 30) {
                    settingLabel("Applies to",
                                 rule.minShiftMinutes == 0
                                 ? "All shifts"
                                 : "Shifts of \(Self.shortHours(rule.minShiftMinutes)) or more")
                }
                .padding(16)
            }
        }
        .tint(AppColor.primary)
        .cardStyle()
        .padding(.top, 12)

        Text(rule.minutes == 0 || rule.isPaid
             ? "Paid breaks don't change your hours or earnings."
             : "Unpaid breaks are taken off your hours and earnings.")
            .font(AppFont.montserrat(11, relativeTo: .caption))
            .foregroundStyle(AppColor.primary.opacity(0.7))
            .padding(.top, 8)
    }

    /// 300 → "5 h", 330 → "5.5 h"
    static func shortHours(_ minutes: Int) -> String {
        minutes % 60 == 0 ? "\(minutes / 60) h" : String(format: "%.1f h", Double(minutes) / 60)
    }

    private func breakBinding<Value>(_ keyPath: WritableKeyPath<BreakRule, Value>) -> Binding<Value> {
        Binding(
            get: { (workplace?.breakRule ?? BreakRule())[keyPath: keyPath] },
            set: { newValue in update { $0.breakRule[keyPath: keyPath] = newValue } }
        )
    }

    // MARK: 작은 조각

    /// 최신 직장 정보를 바꾸고 저장
    private func update(_ change: (inout Workplace) -> Void) {
        guard var latest = workplace else { return }
        change(&latest)
        store.updateWorkplace(latest)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(AppFont.montserrat(16, .bold, relativeTo: .headline))
    }

    private func settingLabel(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
            Text(value)
                .font(AppFont.montserrat(12, relativeTo: .caption))
                .foregroundStyle(AppColor.primary.opacity(0.7))
        }
    }
}

// MARK: - 직장 줄에 보여 줄 한 줄 요약

extension Workplace {
    /// "$17.50/hr · 30 min unpaid break" / "No hourly wage · No break"
    var paySummaryText: String {
        let wageText = wage(on: .now).map { "\(Earnings.money($0.cents))/hr" } ?? "No hourly wage"
        let breakText: String
        if breakRule.minutes == 0 {
            breakText = "No break"
        } else {
            breakText = "\(breakRule.minutes) min \(breakRule.isPaid ? "paid" : "unpaid") break"
        }
        return "\(wageText) · \(breakText)"
    }
}
