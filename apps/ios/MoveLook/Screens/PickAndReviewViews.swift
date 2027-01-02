import SwiftUI
import SessionCore

public struct PickDataScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            DeviceLabelTopBar(
                peerName: coordinator.peerName.isEmpty ? "Galaxy S24" : coordinator.peerName,
                metrics: metrics,
                onHelp: { coordinator.activeSheet = .help }
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("Chọn dữ liệu cần chuyển")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text("\(ViFormatters.formatCount(coordinator.totalSelectedCount)) mục · \(ViFormatters.formatMb(coordinator.totalSelectedSizeMb))")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 14)

            VStack(spacing: 10) {
                PresetCardRow(
                    title: "Chuyển hết",
                    subtitle: "Tất cả ảnh, video, danh bạ, tài liệu và mục tương thích",
                    isSelected: coordinator.selectedPreset == .all,
                    metrics: metrics
                ) {
                    coordinator.applyPreset(.all)
                }

                PresetCardRow(
                    title: "Cơ bản",
                    subtitle: "Ảnh, danh bạ và tài liệu thiết yếu",
                    isSelected: coordinator.selectedPreset == .basic,
                    metrics: metrics
                ) {
                    coordinator.applyPreset(.basic)
                }

                PresetCardRow(
                    title: "Tùy chọn",
                    subtitle: "Chọn từng nhóm, thư mục hoặc tệp riêng lẻ",
                    isSelected: coordinator.selectedPreset == .custom,
                    metrics: metrics
                ) {
                    coordinator.applyPreset(.custom)
                }
            }

            Button {
                coordinator.activeSheet = .unavailableItems
            } label: {
                HStack(spacing: 8) {
                    MoveLookIcon(name: "alert", size: 18)
                    Text("Xem các mục cần đăng nhập hoặc chuyển thủ công")
                        .font(MoveLookFont.bold(metrics.smallFont))
                        .foregroundStyle(MoveLookColors.blueLink)
                    Spacer()
                    MoveLookIcon(name: "next", size: 16)
                }
                .padding(.vertical, 14)
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 10) {
                Divider().overlay(MoveLookColors.footRule)
                PrimaryActionButton(
                    label: "Xem lại",
                    metrics: metrics,
                    enabled: coordinator.totalSelectedCount > 0
                ) {
                    coordinator.proceedToReview()
                }
            }
        }
    }
}

private struct PresetCardRow: View {
    let title: String
    let subtitle: String
    let isSelected: Bool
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
                TriStateTickView(state: isSelected ? .checked : .unchecked)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected ? MoveLookColors.cardSelectedBg : MoveLookColors.cardBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(
                                isSelected ? MoveLookColors.cardSelectedBorder : MoveLookColors.cardBorder,
                                lineWidth: isSelected ? 1.5 : 1.0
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
        VStack(spacing: 0) {
            NavTopBar(
                title: "Tùy chọn dữ liệu",
                metrics: metrics,
                onBack: { coordinator.phase = .pick },
                onHelp: { coordinator.activeSheet = .help }
            )

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(coordinator.categories) { group in
                        Button {
                            coordinator.toggleCategory(group.category)
                        } label: {
                            HStack(spacing: 12) {
                                MoveLookIcon(name: group.category.iconName, size: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.category.titleVi)
                                        .font(MoveLookFont.bold(metrics.baseFont))
                                        .foregroundStyle(MoveLookColors.textPrimary)
                                    Text("\(ViFormatters.formatCount(group.selectedCount)) / \(ViFormatters.formatCount(group.totalCount)) · \(ViFormatters.formatMb(group.selectedSizeMb))")
                                        .font(MoveLookFont.regular(metrics.smallFont))
                                        .foregroundStyle(MoveLookColors.textSecondary)
                                }
                                Spacer()
                                TriStateTickView(
                                    state: group.selectedCount == 0
                                        ? .unchecked
                                        : (group.selectedCount == group.totalCount ? .checked : .partial)
                                )
                            }
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(MoveLookColors.lineDivider)
                    }
                }
            }

            VStack(spacing: 10) {
                Divider().overlay(MoveLookColors.footRule)
                PrimaryActionButton(
                    label: "Xong (\(ViFormatters.formatCount(coordinator.totalSelectedCount)))",
                    metrics: metrics,
                    enabled: coordinator.totalSelectedCount > 0
                ) {
                    coordinator.phase = .review
                }
            }
        }
    }
}

public struct ReviewPlanScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            NavTopBar(
                title: "Rà soát",
                metrics: metrics,
                onBack: { coordinator.phase = .pick },
                onHelp: { coordinator.activeSheet = .help }
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("Sẵn sàng chuyển \(ViFormatters.formatMb(coordinator.totalSelectedSizeMb))")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text("Bản gốc trên máy gửi được giữ nguyên.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(coordinator.categories.filter { $0.selectedCount > 0 }) { grp in
                        HStack(spacing: 12) {
                            MoveLookIcon(name: grp.category.iconName, size: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(grp.category.titleVi)
                                    .font(MoveLookFont.bold(metrics.baseFont))
                                    .foregroundStyle(MoveLookColors.textPrimary)
                                Text("→ \(grp.category.destinationLabel(receiver: .ios))")
                                    .font(MoveLookFont.regular(metrics.smallFont))
                                    .foregroundStyle(MoveLookColors.textSecondary)
                            }
                            Spacer()
                            Text(ViFormatters.formatCount(grp.selectedCount))
                                .font(MoveLookFont.bold(metrics.baseFont))
                                .foregroundStyle(MoveLookColors.textPrimary)
                        }
                        .padding(.vertical, 11)
                        Divider().overlay(MoveLookColors.lineDivider)
                    }
                }
            }

            VStack(spacing: 10) {
                Divider().overlay(MoveLookColors.footRule)
                PrimaryActionButton(label: "Bắt đầu chuyển", metrics: metrics) {
                    coordinator.phase = .run
                }
            }
        }
    }
}
