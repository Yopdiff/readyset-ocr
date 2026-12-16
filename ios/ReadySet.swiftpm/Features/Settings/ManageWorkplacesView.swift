import SwiftUI

struct ManageWorkplacesView: View {
    @EnvironmentObject private var store: ShiftStore
    
    /// 지금 떠 있는 창
    private enum ActiveDialog {
        case add
        case edit(Workplace)
        case delete(Workplace)
    }
    @State private var dialog: ActiveDialog?
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Manage Workplaces")
                    .font(AppFont.montserrat(26, .bold, relativeTo: .largeTitle))
                    .padding(.top, 8)
                Text("Manage your workplaces and employee names.")
                    .font(AppFont.montserrat(12, relativeTo: .footnote))
                    .foregroundStyle(AppColor.primary.opacity(0.7))
                    .padding(.top, 4)
                
                VStack(spacing: 8) {
                    if store.workplaces.isEmpty {
                        Text("No workplaces yet. Add one to get started.")
                            .font(AppFont.montserrat(13, relativeTo: .subheadline))
                            .foregroundStyle(AppColor.primary.opacity(0.6))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                    
                    ForEach(store.workplaces) { workplace in
                        WorkplaceRow(
                            workplace: workplace,
                            onEdit: { show(.edit(workplace)) },
                            onDelete: { show(.delete(workplace)) },
                            onRemoveAlias: { label in store.removeAlias(label, from: workplace.id) }
                        )
                    }
                    
                    Button {
                        show(.add)
                    } label: {
                        Text("+ Add new workplace")
                            .font(AppFont.montserrat(13, .medium, relativeTo: .subheadline))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                            .cardStyle()
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 24)
            }
            .foregroundStyle(AppColor.primary)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(AppColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(dialog != nil)
        .toolbar(.hidden, for: .tabBar)
        .overlay {
            if let dialog {
                dialogView(dialog)
                    .transition(.opacity)
            }
        }
    }
    
    // MARK: - 창
    
    @ViewBuilder
    private func dialogView(_ dialog: ActiveDialog) -> some View {
        switch dialog {
        case .add:
            WorkplaceDialog(
                addingWithWage: "Add New Workplace",
                saveTitle: "Save Workplace",
                onSave: { name, nameOnSchedule, closingMinutes, wageCents in
                    var workplace = store.addWorkplace(name: name, nameOnSchedule: nameOnSchedule)
                    if closingMinutes != nil || wageCents != nil {
                        workplace.closingMinutes = closingMinutes
                        // 새 직장의 첫 시급은 오늘부터 (날짜는 Pay & breaks에서 바꿀 수 있어요)
                        if let wageCents {
                            workplace.setFirstWage(cents: wageCents, startsOn: .now)
                        }
                        store.updateWorkplace(workplace)
                    }
                    close()
                },
                onClose: close
            )
            
        case .edit(let workplace):
            WorkplaceDialog(
                title: "Edit Workplace",
                saveTitle: "Save Changes",
                initialName: workplace.name,
                initialNameOnSchedule: workplace.nameOnSchedule,
                initialClosingMinutes: workplace.closingMinutes,
                onSave: { name, nameOnSchedule, closingMinutes in
                    // 창을 여는 동안 바뀌었을 수 있으니 최신 정보를 가져와 수정
                    if var latest = store.workplaces.first(where: { $0.id == workplace.id }) {
                        latest.name = name
                        latest.nameOnSchedule = nameOnSchedule
                        latest.closingMinutes = closingMinutes
                        store.updateWorkplace(latest)
                    }
                    close()
                },
                onClose: close
            )
            
        case .delete(let workplace):
            DeleteWorkplaceDialog(
                workplaceName: workplace.name,
                futureShiftCount: store.futureShifts(of: workplace.id).count,
                onDelete: {
                    store.deleteWorkplace(workplace.id)
                    close()
                },
                onDeleteWithShifts: {
                    store.deleteWorkplace(workplace.id, deleteFutureShifts: true)
                    close()
                },
                onClose: close
            )
        }
    }
    
    private func show(_ newDialog: ActiveDialog) {
        withAnimation { dialog = newDialog }
    }
    
    private func close() {
        withAnimation { dialog = nil }
    }
}

// MARK: - 직장 한 줄
struct WorkplaceRow: View {
    let workplace: Workplace
    let onEdit: () -> Void
    let onDelete: () -> Void
    var onRemoveAlias: (String) -> Void = { _ in }
    @ObservedObject private var premium = PremiumAccess.shared
    
    /// "Employee name: Taylor · Closes 10:00 PM"
    private var detailText: String {
        var parts = [workplace.nameOnSchedule.isEmpty
                     ? "No employee name"
                     : "Employee name: \(workplace.nameOnSchedule)"]
        if let minutes = workplace.closingMinutes {
            parts.append("Closes \(ClosingTime.text(minutes))")
        }
        return parts.joined(separator: " · ")
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(action: onEdit) {
                    HStack(spacing: 12) {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .medium))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            WorkplaceLabel(workplace: workplace, font: AppFont.montserrat(14, .semibold, relativeTo: .subheadline))
                            Text(detailText)
                                .font(AppFont.montserrat(11, relativeTo: .caption))
                                .foregroundStyle(AppColor.primary.opacity(0.7))
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit workplace")
            
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete \(workplace.name)")
            }
            // 시급·휴게 화면으로 이동
            Divider()
            NavigationLink {
                WorkplacePayView(workplaceID: workplace.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "dollarsign.circle")
                        .font(.system(size: 14, weight: .medium))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pay & breaks")
                            .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
                        Text(workplace.paySummaryText)
                            .font(AppFont.montserrat(11, relativeTo: .caption))
                            .foregroundStyle(AppColor.primary.opacity(0.7))
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            // 이 직장의 기상 시간과 출퇴근 버스
            Divider()
            NavigationLink {
                WorkplaceCommuteView(workplaceID: workplace.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "bus")
                        .font(.system(size: 14, weight: .medium))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Commute")
                            .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
                        Text(workplace.commuteSummaryText)
                            .font(AppFont.montserrat(11, relativeTo: .caption))
                            .foregroundStyle(AppColor.primary.opacity(0.7))
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 직장 위치 화면으로 이동 (교통 준비, Premium). 주소가 필요할 때만 보여요
            if TransitFeature.needsAddresses {
                Divider()
                NavigationLink {
                    WorkplaceLocationView(workplaceID: workplace.id)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.circle")
                            .font(.system(size: 14, weight: .medium))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Location")
                                .font(AppFont.montserrat(13, .semibold, relativeTo: .subheadline))
                            if premium.isUnlocked(.transit) {
                                Text(workplace.location?.summaryText ?? "Not set")
                                    .font(AppFont.montserrat(11, relativeTo: .caption))
                                    .foregroundStyle(AppColor.primary.opacity(0.7))
                                    .lineLimit(1)
                            } else {
                                Label("Locked", systemImage: "lock.fill")
                                    .font(AppFont.montserrat(11, relativeTo: .caption))
                                    .foregroundStyle(AppColor.primary.opacity(0.7))
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            
            // 근무표에서 "나"라고 고른 이름들 (자동 매칭에 쓰임). 잘못 고른 이름을 여기서 지울 수 있어요
            if !workplace.aliases.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Names we look for on this schedule")
                        .font(AppFont.montserrat(11, .medium, relativeTo: .caption))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                    FlowChips(labels: workplace.aliases, onRemove: onRemoveAlias)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .cardStyle()
    }
}

#Preview {
    NavigationStack {
        ManageWorkplacesView()
    }
    .environmentObject(ShiftStore.sample)
}

// MARK: - 지울 수 있는 이름표들 (줄이 넘치면 다음 줄로)
struct FlowChips: View {
    let labels: [String]
    let onRemove: (String) -> Void
    
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6, alignment: .leading)],
                  alignment: .leading, spacing: 6) {
            ForEach(labels, id: \.self) { label in
                Button {
                    onRemove(label)
                } label: {
                    HStack(spacing: 4) {
                        Text(label)
                            .lineLimit(1)
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(AppFont.montserrat(12, relativeTo: .caption))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .overlay(Capsule().stroke(AppColor.muted, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop looking for \(label)")
            }
        }
    }
}
