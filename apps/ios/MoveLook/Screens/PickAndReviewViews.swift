import SwiftUI
import SessionCore

public struct PickDataScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let etaPart = coordinator.estimatedSeconds.map { " · Khoảng \(ViFormatters.formatDurationSeconds($0))" } ?? ""
        let basicLabel = coordinator.categories
            .filter { $0.category.basicIncluded && $0.totalCount > 0 }
            .map { $0.category.titleVi }
            .joined(separator: " · ")
        let hasAnySelection = coordinator.selectedItemCount > 0 || coordinator.selectedAppCount > 0

        VStack(spacing: 0) {
            NavTopBar(
                title: "Máy nhận",
                metrics: metrics,
                onBack: { coordinator.requestCancelConfirmation() },
                onHelp: { coordinator.activeSheet = .help }
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("Chọn dữ liệu")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(ViFormatters.formatMb(coordinator.selectedTotalSizeMb))
                    .font(MoveLookFont.bold(metrics.h1Size))
                    .tracking(-0.045 * metrics.h1Size)
                    .foregroundStyle(MoveLookColors.textPrimary)
                    .padding(.top, 4)

                Text("\(ViFormatters.formatCount(coordinator.selectedItemCount)) mục\(etaPart)")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 6)

            Button {
                coordinator.activeSheet = .unavailableItems
            } label: {
                HStack(spacing: 10) {
                    MoveLookIcon(name: "phone", size: 22)
                    Text("Mục cần lưu ý")
                        .font(MoveLookFont.bold(metrics.baseFont * 0.96))
                        .foregroundStyle(MoveLookColors.textPrimary)
                    Spacer()
                    MoveLookIcon(name: "next", size: 17)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 10) {
                PresetCardRow(
                    title: "Chuyển hết",
                    subtitle: "Tất cả mục có thể chuyển",
                    isSelected: coordinator.selectedPreset == .all,
                    isNavigation: false,
                    metrics: metrics
                ) {
                    coordinator.applyPreset(.all)
                }

                PresetCardRow(
                    title: "Cơ bản",
                    subtitle: basicLabel.isEmpty ? "Không có dữ liệu" : basicLabel,
                    isSelected: coordinator.selectedPreset == .basic,
                    isNavigation: false,
                    metrics: metrics
                ) {
                    coordinator.applyPreset(.basic)
                }

                PresetCardRow(
                    title: "Tùy chọn",
                    subtitle: "Chọn từng mục",
                    isSelected: coordinator.selectedPreset == .custom,
                    isNavigation: true,
                    metrics: metrics
                ) {
                    coordinator.applyPreset(.custom)
                }
            }

            Spacer()

            VStack(spacing: 10) {
                PrimaryActionButton(
                    label: hasAnySelection ? "Tiếp tục" : "Chọn dữ liệu khác",
                    metrics: metrics
                ) {
                    if hasAnySelection {
                        coordinator.proceedToReview()
                    } else {
                        coordinator.applyPreset(.custom)
                    }
                }
            }
        }
    }
}

private struct PresetCardRow: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
    let isNavigation: Bool
    let metrics: MoveLookMetrics
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(MoveLookFont.bold(metrics.baseFont * 1.06))
                        .foregroundStyle(MoveLookColors.textPrimary)
                    Text(subtitle)
                        .font(MoveLookFont.regular(metrics.smallFont))
                        .foregroundStyle(MoveLookColors.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                if isNavigation {
                    MoveLookIcon(name: "next", size: 18)
                } else {
                    TriStateTickView(state: isSelected ? .checked : .unchecked)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected && !isNavigation ? MoveLookColors.cardSelectedBg : MoveLookColors.cardBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(
                                isSelected && !isNavigation ? MoveLookColors.cardSelectedBorder : MoveLookColors.cardBorder,
                                lineWidth: isSelected && !isNavigation ? 1.5 : 1.0
                            )
                    )
            )
        }
        .buttonStyle(V31ScaleButtonStyle())
    }
}

public struct CustomCategoriesScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let allSelected = !coordinator.categories.isEmpty && coordinator.categories.allSatisfy { $0.selectedCount == $0.totalCount }
        let appsPart = coordinator.selectedAppCount > 0 ? " · \(coordinator.selectedAppCount) ứng dụng" : ""
        let countsLabel = "\(ViFormatters.formatCount(coordinator.selectedItemCount)) mục\(appsPart) · \(ViFormatters.formatMb(coordinator.selectedTotalSizeMb))"
        let canProceed = coordinator.selectedItemCount > 0 || coordinator.selectedAppCount > 0
        let showEligible = coordinator.customTab != .attention
        let showBlocked = coordinator.customTab != .transferable
        let catByIndex = Dictionary(uniqueKeysWithValues: coordinator.categories.map { ($0.category.rawValue, $0) })
        let lims = coordinator.limitationsList

        VStack(spacing: 0) {
            NavTopBar(
                title: "Máy nhận",
                metrics: metrics,
                onBack: { coordinator.returnFromCustomToPick() },
                onHelp: { coordinator.activeSheet = .help }
            )

            Text("Tùy chọn")
                .font(MoveLookFont.bold(metrics.h2Size))
                .tracking(-0.038 * metrics.h2Size)
                .foregroundStyle(MoveLookColors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .padding(.bottom, 4)

            HStack {
                Text(countsLabel)
                    .font(MoveLookFont.regular(metrics.baseFont * 0.93))
                    .foregroundStyle(MoveLookColors.textSecondary)
                Spacer()
                if coordinator.customTab != .attention && !coordinator.categories.isEmpty {
                    Button {
                        coordinator.toggleSelectAllEligible()
                    } label: {
                        Text(allSelected ? "Bỏ chọn hết" : "Chọn tất cả")
                            .font(MoveLookFont.bold(metrics.baseFont * 0.93))
                            .foregroundStyle(MoveLookColors.blueLink)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 36)

            // 3-tab segmented control (.tabs25: 1 : 1.42 : 1 proportional widths)
            GeometryReader { tabGeo in
                let totalW = max(100, tabGeo.size.width - 16)
                let unit = totalW / 3.42
                HStack(spacing: 4) {
                    CustomTabPill(title: "Tất cả", width: unit, isActive: coordinator.customTab == .all, metrics: metrics) {
                        coordinator.customTab = .all
                    }
                    CustomTabPill(title: "Có thể chuyển", width: unit * 1.42, isActive: coordinator.customTab == .transferable, metrics: metrics) {
                        coordinator.customTab = .transferable
                    }
                    CustomTabPill(title: "Cần lưu ý", width: unit, isActive: coordinator.customTab == .attention, metrics: metrics) {
                        coordinator.customTab = .attention
                    }
                }
                .padding(4)
            }
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(MoveLookColors.segBg))
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 0) {
                    if showEligible && coordinator.categories.isEmpty {
                        Text("Máy gửi chưa chia sẻ mục nào. Kiểm tra quyền trên máy gửi hoặc thêm tệp qua mục Trợ giúp.")
                            .font(MoveLookFont.regular(metrics.baseFont))
                            .foregroundStyle(MoveLookColors.textSecondary)
                            .padding(.vertical, 18)
                    }

                    if showEligible {
                        ForEach(0..<5, id: \.self) { idx in
                            if let group = catByIndex[idx] {
                                EligibleGroupRowView(coordinator: coordinator, group: group, metrics: metrics)
                            }
                        }
                    }

                    if showBlocked, let firstLim = lims.first {
                        LimitationBoundaryRowView(limitation: firstLim, metrics: metrics) {
                            coordinator.activeSheet = .limitationWhy(firstLim.index)
                        }
                    }

                    if showEligible {
                        ForEach(5..<10, id: \.self) { idx in
                            if let group = catByIndex[idx] {
                                EligibleGroupRowView(coordinator: coordinator, group: group, metrics: metrics)
                            }
                        }
                    }

                    if showBlocked && lims.count > 1 {
                        ForEach(Array(lims.dropFirst())) { lim in
                            LimitationBoundaryRowView(limitation: lim, metrics: metrics) {
                                coordinator.activeSheet = .limitationWhy(lim.index)
                            }
                        }
                    }
                }
            }

            VStack(spacing: 10) {
                Divider().overlay(MoveLookColors.footRule)
                if canProceed {
                    PrimaryActionButton(
                        label: "Tiếp tục",
                        metrics: metrics
                    ) {
                        coordinator.proceedToReview()
                    }
                } else {
                    Text("Chọn ít nhất một nhóm dữ liệu")
                        .font(MoveLookFont.regular(metrics.baseFont))
                        .foregroundStyle(MoveLookColors.textSecondary)
                        .frame(height: 44)
                }
            }
        }
    }
}

private struct EligibleGroupRowView: View {
    @ObservedObject var coordinator: IOSSessionCoordinator
    let group: IOSCategoryGroup
    let metrics: MoveLookMetrics

    var body: some View {
        let extraSuffix: String = {
            switch group.category {
            case .apps: return " · Tìm bản phù hợp"
            case .wallpaper: return " · Chỉ tệp ảnh"
            default: return " · \(ViFormatters.formatMb(group.selectedSizeMb))"
            }
        }()
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    coordinator.openCategoryItems(group.category)
                } label: {
                    HStack(spacing: 12) {
                        MoveLookIcon(name: group.category.iconName, size: 24)
                            .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.category.titleVi)
                                .font(MoveLookFont.bold(metrics.baseFont))
                                .foregroundStyle(MoveLookColors.textPrimary)
                            Text("\(ViFormatters.formatCount(group.selectedCount)) / \(ViFormatters.formatCount(group.totalCount))\(extraSuffix)")
                                .font(MoveLookFont.regular(metrics.smallFont))
                                .foregroundStyle(MoveLookColors.textSecondary)
                        }
                        Spacer()
                        MoveLookIcon(name: "next", size: 16)
                    }
                    .frame(minHeight: 64)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    coordinator.toggleCategory(group.category)
                } label: {
                    TriStateTickView(
                        state: group.selectedCount <= 0
                            ? .unchecked
                            : (group.selectedCount >= group.totalCount ? .checked : .partial)
                    )
                    .frame(width: 44, height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider().overlay(MoveLookColors.lineDivider)
        }
    }
}

private struct LimitationBoundaryRowView: View {
    let limitation: IOSLimitationItem
    let metrics: MoveLookMetrics
    let onExplain: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                HStack(spacing: 12) {
                    MoveLookIcon(name: limitation.iconName, size: 24, tone: .disabled)
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(limitation.title)
                            .font(MoveLookFont.bold(metrics.baseFont))
                            .foregroundStyle(Color(hex: 0x455670))
                        Text(limitation.shortWhy)
                            .font(MoveLookFont.regular(metrics.smallFont))
                            .foregroundStyle(MoveLookColors.textSecondary)
                    }
                    Spacer()
                }
                .opacity(0.6)
                .padding(.vertical, 9)

                Button(action: onExplain) {
                    MoveLookIcon(name: "alert", size: 21)
                        .frame(width: 44, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider().overlay(MoveLookColors.lineDivider)
        }
    }
}

private struct CustomTabPill: View {
    let title: String
    let width: CGFloat
    let isActive: Bool
    let metrics: MoveLookMetrics
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(title)
                .font(MoveLookFont.bold(metrics.baseFont * 0.88))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(isActive ? MoveLookColors.textPrimary : MoveLookColors.textSecondary)
                .frame(width: width, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(isActive ? Color.white : Color.clear)
                        .shadow(color: isActive ? Color(hex: 0x193263, alpha: 0.07) : .clear, radius: 2, x: 0, y: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

public struct CategoryItemsScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let cat = coordinator.activeCategory
        let items = coordinator.categories.first(where: { $0.category == cat })?.items ?? []
        let allChecked = !items.isEmpty && items.allSatisfy(\.selected)

        VStack(spacing: 0) {
            NavTopBar(
                title: "Tùy chọn",
                metrics: metrics,
                onBack: { coordinator.phase = .custom },
                onHelp: { coordinator.activeSheet = .help }
            )

            Text(cat.titleVi)
                .font(MoveLookFont.bold(metrics.h2Size))
                .tracking(-0.038 * metrics.h2Size)
                .foregroundStyle(MoveLookColors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .padding(.bottom, 4)

            PlainActionButton(
                label: allChecked ? "Bỏ chọn hết" : "Chọn tất cả",
                metrics: metrics
            ) {
                coordinator.toggleAllInActiveCategory()
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    if cat == .apps, coordinator.limitationsList.count > 12 {
                        LimitationBoundaryRowView(limitation: coordinator.limitationsList[12], metrics: metrics) {
                            coordinator.activeSheet = .limitationWhy(12)
                        }
                    } else if cat == .videos, coordinator.limitationsList.count > 13 {
                        LimitationBoundaryRowView(limitation: coordinator.limitationsList[13], metrics: metrics) {
                            coordinator.activeSheet = .limitationWhy(13)
                        }
                    }

                    ForEach(items) { item in
                        Button {
                            coordinator.toggleSingleItem(item.id)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayName)
                                        .font(MoveLookFont.bold(metrics.baseFont))
                                        .foregroundStyle(MoveLookColors.textPrimary)
                                        .lineLimit(1)
                                    if item.category != .apps {
                                        Text(ViFormatters.formatBytes(item.sizeBytes))
                                            .font(MoveLookFont.regular(metrics.smallFont))
                                            .foregroundStyle(MoveLookColors.textSecondary)
                                    }
                                }
                                Spacer()
                                TriStateTickView(state: item.selected ? .checked : .unchecked)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(MoveLookColors.lineDivider)
                    }
                }
            }

            VStack(spacing: 10) {
                Divider().overlay(MoveLookColors.footRule)
                PrimaryActionButton(label: "Xong", metrics: metrics) {
                    coordinator.phase = .custom
                }
            }
        }
    }
}

public struct ReviewPlanScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let etaPart = coordinator.estimatedSeconds.map { " · Khoảng \(ViFormatters.formatDurationSeconds($0))" } ?? ""
        let topSummary = coordinator.selectedItemCount > 0
            ? "\(ViFormatters.formatCount(coordinator.selectedItemCount)) mục · \(ViFormatters.formatMb(coordinator.selectedTotalSizeMb))\(etaPart)"
            : "\(coordinator.selectedAppCount) ứng dụng"

        VStack(spacing: 0) {
            NavTopBar(
                title: "Máy nhận",
                metrics: metrics,
                onBack: { coordinator.backFromReview() },
                onHelp: { coordinator.activeSheet = .help }
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("Trước khi chuyển")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(topSummary)
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if coordinator.insufficientStorageShortfallMb > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Thiếu \(ViFormatters.formatMb(coordinator.insufficientStorageShortfallMb))")
                                .font(MoveLookFont.bold(metrics.baseFont))
                                .foregroundStyle(MoveLookColors.dangerText)
                            Text("Cần thêm dung lượng cho tệp nhận và vùng lưu tạm.")
                                .font(MoveLookFont.regular(metrics.smallFont))
                                .foregroundStyle(MoveLookColors.textSecondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color(hex: 0xFFF1EF)))
                        .padding(.bottom, 8)
                    }

                    if coordinator.selectedItemCount > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(ViFormatters.formatMb(coordinator.selectedTotalSizeMb)) cần truyền")
                                .font(MoveLookFont.bold(metrics.baseFont))
                                .foregroundStyle(MoveLookColors.textPrimary)
                            Text("Bản gốc trên máy gửi được giữ nguyên.")
                                .font(MoveLookFont.regular(metrics.smallFont))
                                .foregroundStyle(MoveLookColors.textSecondary)
                            if !coordinator.priorityGroupsSummary.isEmpty {
                                Text("Ưu tiên \(coordinator.priorityGroupsSummary)")
                                    .font(MoveLookFont.regular(metrics.smallFont))
                                    .foregroundStyle(MoveLookColors.textSecondary)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 19, style: .continuous).fill(MoveLookColors.reviewCardBg))
                        .padding(.bottom, 6)
                    }

                    Button {
                        coordinator.activeSheet = .unavailableItems
                    } label: {
                        HStack(spacing: 10) {
                            MoveLookIcon(name: "phone", size: 22)
                            Text("Mục cần lưu ý")
                                .font(MoveLookFont.bold(metrics.baseFont * 0.96))
                                .foregroundStyle(MoveLookColors.textPrimary)
                            Spacer()
                            MoveLookIcon(name: "next", size: 17)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)

                    ForEach(coordinator.categories.filter { $0.selectedCount > 0 }) { grp in
                        HStack(spacing: 12) {
                            MoveLookIcon(name: grp.category.iconName, size: 24)
                                .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(grp.category.titleVi)
                                    .font(MoveLookFont.regular(metrics.baseFont))
                                    .foregroundStyle(MoveLookColors.textPrimary)
                                Text(grp.category == .apps
                                     ? "Đối chiếu · \(grp.category.destinationLabel(receiver: .ios))"
                                     : grp.category.destinationLabel(receiver: .ios))
                                    .font(MoveLookFont.regular(metrics.smallFont))
                                    .foregroundStyle(MoveLookColors.textSecondary)
                            }
                            Spacer()
                            Text(ViFormatters.formatCount(grp.selectedCount))
                                .font(MoveLookFont.bold(metrics.baseFont))
                                .monospacedDigit()
                                .foregroundStyle(MoveLookColors.textPrimary)
                        }
                        .padding(.vertical, 12)
                        Divider().overlay(MoveLookColors.lineDivider)
                    }
                }
            }

            VStack(spacing: 10) {
                Divider().overlay(MoveLookColors.footRule)
                PrimaryActionButton(label: "Bắt đầu chuyển", metrics: metrics) {
                    coordinator.approvePlanAndStartTransfer()
                }
            }
        }
    }
}
