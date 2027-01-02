import SwiftUI
import SessionCore

public struct LiveTransferScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let isScan = (coordinator.phase == .scanManifest)
        let isVerify = (coordinator.phase == .verify)

        let titleText: String = {
            if coordinator.isPaused { return "Đã tạm dừng" }
            if isScan { return "Đang tìm dữ liệu" }
            if isVerify { return "Đang kiểm tra" }
            return coordinator.role == .sender ? "Đang gửi" : "Đang nhận"
        }()

        let subtitleText: String = {
            if isScan {
                return coordinator.isPaused ? "Tiến độ đã được giữ" : coordinator.scanSubtitle
            }
            return coordinator.transferSpeedEta
        }()

        let groupLabel = isScan ? coordinator.scanCurrentCategoryName : coordinator.activeGroupTitle
        let groupCountText = isScan
            ? ViFormatters.formatCount(coordinator.scanCategoryFound)
            : coordinator.activeGroupProgressText
        let barFraction: CGFloat = isScan ? 0.38 : CGFloat(coordinator.activeGroupFraction)
        let bottomSmallText = isScan
            ? "Đã tìm thấy \(ViFormatters.formatCount(coordinator.scanOverallFound)) mục"
            : coordinator.bytesProgressText

        VStack(spacing: 0) {
            DeviceLabelTopBar(
                peerName: coordinator.peerName.isEmpty ? coordinator.localDeviceName : coordinator.peerName,
                metrics: metrics,
                onHelp: { coordinator.activeSheet = .help }
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(titleText)
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                if isScan {
                    Text(ViFormatters.formatCount(coordinator.scanOverallFound))
                        .font(MoveLookFont.bold(metrics.bigPercentSize))
                        .tracking(-0.055 * metrics.bigPercentSize)
                        .monospacedDigit()
                        .foregroundStyle(MoveLookColors.textPrimary)
                } else {
                    let hasReadyPill = !coordinator.readyStagedText.isEmpty
                    (
                        Text("\(coordinator.progressPercent)")
                            .font(MoveLookFont.bold(metrics.bigPercentSize))
                            .foregroundColor(MoveLookColors.textPrimary)
                        + Text("%")
                            .font(MoveLookFont.bold(hasReadyPill ? metrics.bigPercentSize : metrics.bigPercentSize * 0.5))
                            .foregroundColor(hasReadyPill ? MoveLookColors.textPrimary : MoveLookColors.textMuted)
                    )
                    .tracking(-0.055 * metrics.bigPercentSize)
                    .monospacedDigit()
                }

                Text(subtitleText)
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)

            TransferField(
                isHome: false,
                isPaused: coordinator.isPaused
            )
            .frame(height: 0.25 * metrics.height)
            .padding(.vertical, 8)

            Spacer(minLength: 4)

            if !isScan && !coordinator.readyStagedText.isEmpty {
                Button {
                    coordinator.activeSheet = .liveQueue
                } label: {
                    HStack {
                        Text(coordinator.readyStagedText)
                            .font(MoveLookFont.bold(metrics.baseFont * 0.92))
                            .foregroundStyle(Color(hex: 0x1B4D84))
                        Spacer()
                        MoveLookIcon(name: "next", size: 18)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color(hex: 0xEAF3FD)))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 10)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(groupLabel)
                        .font(MoveLookFont.bold(metrics.baseFont * 1.12))
                        .foregroundStyle(MoveLookColors.textPrimary)
                    Spacer()
                    Text(groupCountText)
                        .font(MoveLookFont.regular(metrics.baseFont))
                        .monospacedDigit()
                        .foregroundStyle(MoveLookColors.textPrimary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(MoveLookColors.progressTrack)
                            .frame(height: 6)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        MoveLookColors.progressStart,
                                        MoveLookColors.progressMid,
                                        MoveLookColors.progressEnd
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(
                                width: max(6, geo.size.width * min(1.0, max(0.0, barFraction))),
                                height: 6
                            )
                    }
                }
                .frame(height: 6)

                Text(bottomSmallText)
                    .font(MoveLookFont.regular(metrics.smallFont))
                    .monospacedDigit()
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .padding(.bottom, 14)

            VStack(spacing: 7) {
                if isVerify {
                    SecondaryActionButton(label: "Xem tiến độ", metrics: metrics) {
                        coordinator.activeSheet = .liveQueue
                    }
                } else {
                    SecondaryActionButton(
                        label: coordinator.isPaused ? "Tiếp tục" : "Tạm dừng",
                        metrics: metrics,
                        iconName: coordinator.isPaused ? "play" : "pause"
                    ) {
                        coordinator.togglePauseResume()
                    }
                    PlainActionButton(label: "Hủy", metrics: metrics, isDanger: true) {
                        coordinator.requestCancelConfirmation()
                    }
                }
            }
        }
    }
}

public struct OrganizeSortScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            DeviceLabelTopBar(
                peerName: coordinator.localDeviceName,
                metrics: metrics
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("Đang sắp xếp")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.038 * metrics.h2Size)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text("Có thể ngắt kết nối máy gửi.")
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)

            Spacer()

            MoveLookMark(size: 84, animateWaitingLoop: true)
                .padding(.bottom, 24)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Dữ liệu")
                        .font(MoveLookFont.bold(16))
                        .foregroundStyle(MoveLookColors.textPrimary)
                    Spacer()
                    Text(coordinator.organizeCountText)
                        .font(MoveLookFont.bold(16))
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: 0x2365C9))
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(MoveLookColors.progressTrack).frame(height: 6)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [MoveLookColors.progressStart, MoveLookColors.progressMid, MoveLookColors.progressEnd],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(6, geo.size.width * CGFloat(coordinator.organizeFraction)), height: 6)
                    }
                }
                .frame(height: 6)

                Text(coordinator.organizeSubtitle)
                    .font(MoveLookFont.regular(14))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }

            Spacer()

            VStack(spacing: 10) {
                Divider().overlay(MoveLookColors.footRule)
                SecondaryActionButton(label: "Xem chi tiết", metrics: metrics) {
                    coordinator.activeSheet = .reportReceipts
                }
            }
        }
    }
}

/// Sender Completion Screen (`R01`): Transparent animated check.svg + "Đã gửi xong" + "Có thể ngắt kết nối."
public struct SenderDoneScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        let sentMb = coordinator.report?.sentTotalSizeMb ?? coordinator.selectedTotalSizeMb
        let peer = coordinator.report?.receiverName.isEmpty == false ? coordinator.report!.receiverName : coordinator.peerName
        let detail = (sentMb > 0 && !peer.isEmpty)
            ? "\(ViFormatters.formatMb(sentMb)) đến \(peer)\nCó thể ngắt kết nối."
            : "Có thể ngắt kết nối."

        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 16) {
                AnimatedCheckGlyph(size: metrics.isCompact ? 54 : 64)

                Text("Đã gửi xong")
                    .font(MoveLookFont.bold(metrics.h2Size))
                    .tracking(-0.048 * metrics.h2Size)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(detail)
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textSecondary)
            }

            Spacer()

            PrimaryActionButton(label: "Xong", metrics: metrics) {
                coordinator.finishAndCloseReport()
            }
        }
    }
}

/// Locked V31 Receiver Report Screen (`reference/MoveLook-Report-V31.html`) in SwiftUI.
/// Strictly whole-row fitting (`resize30` equivalent) — zero half-cut rows.
public struct ReceiverReportV31View: View {
    public let report: IOSReportModel
    public let expandedAllRows: Bool
    public let metrics: MoveLookMetrics
    public let onToggleExpandAll: () -> Void
    public let onOpenDetails: () -> Void
    public let onOpenStorageSizes: () -> Void
    public let onOpenCategory: (DataCategory) -> Void
    public let onOpenFollowUps: () -> Void
    public let onContinueProcessing: () -> Void
    public let onDone: () -> Void

    public var body: some View {
        VStack(spacing: 0) {
            ReportTopBar(metrics: metrics, onDetails: onOpenDetails)

            // Hero header: centered transparent animated check.svg (or alert.svg) + headline + meta
            VStack(spacing: 4) {
                if report.isComplete {
                    AnimatedCheckGlyph(size: metrics.isCompact ? 42 : 52)
                        .padding(.top, metrics.isCompact ? 2 : 8)
                        .padding(.bottom, metrics.isCompact ? 4 : 10)
                } else {
                    MoveLookIcon(name: "alert", size: metrics.isCompact ? 42 : 52)
                        .padding(.top, metrics.isCompact ? 2 : 8)
                        .padding(.bottom, metrics.isCompact ? 4 : 10)
                }

                Text(report.headline)
                    .font(MoveLookFont.bold(metrics.isCompact ? 23 : 26))
                    .tracking(-0.9)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text("Từ \(report.senderName) · \(report.durationText)")
                    .font(MoveLookFont.regular(13))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(MoveLookColors.reportSub)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 12)

            // 3-column quantitative proof summary with 2 thin vertical lines
            HStack(spacing: 0) {
                if report.isAppsOnly {
                    ReportStatCol(
                        value: "\(report.plannedAppsCount)",
                        label: "Ứng dụng đối chiếu"
                    )
                } else {
                    ReportStatCol(
                        value: ViFormatters.formatReportAmountMb(report.newSavedSizeMb),
                        label: "Đã lưu mới"
                    )
                    Rectangle().fill(MoveLookColors.reportRule).frame(width: 1, height: 32)
                    ReportStatCol(
                        value: ViFormatters.formatCount(report.newSavedCount),
                        label: "Mục mới"
                    )
                    Rectangle().fill(MoveLookColors.reportRule).frame(width: 1, height: 32)
                    ReportStatCol(
                        value: ViFormatters.formatCount(report.existingCount),
                        label: "Đã có sẵn"
                    )
                }
            }
            .padding(.bottom, 12)

            // 10pt Storage bar30 + legend30
            if !report.isAppsOnly && !report.storageSegments.isEmpty {
                Button(action: onOpenStorageSizes) {
                    VStack(spacing: 8) {
                        GeometryReader { barGeo in
                            let totalMb = max(0.001, report.storageSegments.reduce(0.0) { $0 + $1.sizeMb })
                            HStack(spacing: 2) {
                                ForEach(report.storageSegments) { seg in
                                    let w = max(6, barGeo.size.width * CGFloat(seg.sizeMb / totalMb) - 2)
                                    let color = seg.isOther || seg.categoryIndex < 0
                                        ? MoveLookColors.tint30Other
                                        : MoveLookColors.tint30[seg.categoryIndex % MoveLookColors.tint30.count]
                                    Rectangle()
                                        .fill(color)
                                        .frame(width: w, height: 10)
                                }
                            }
                            .clipShape(Capsule())
                        }
                        .frame(height: 10)

                        HStack(spacing: 12) {
                            ForEach(report.storageSegments.prefix(4)) { seg in
                                let color = seg.isOther || seg.categoryIndex < 0
                                    ? MoveLookColors.tint30Other
                                    : MoveLookColors.tint30[seg.categoryIndex % MoveLookColors.tint30.count]
                                HStack(spacing: 5) {
                                    Circle().fill(color).frame(width: 7, height: 7)
                                    Text(seg.label)
                                        .font(MoveLookFont.regular(12))
                                        .foregroundStyle(MoveLookColors.reportSub)
                                }
                            }
                            Spacer()
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.bottom, 10)
            }

            Rectangle()
                .fill(MoveLookColors.reportRule)
                .frame(height: 1)

            // Section header + whole-row category fitting (never clips a row in half)
            GeometryReader { listGeo in
                let headerHeight: CGFloat = metrics.isCompact ? 38 : 42
                let rowHeight: CGFloat = metrics.isCompact ? 42 : 46
                let availForRows = max(rowHeight, listGeo.size.height - headerHeight)
                let maxWholeRows = max(1, Int(floor(availForRows / rowHeight)))
                let allRows = report.categoryRows
                let canCollapse = allRows.count > maxWholeRows
                let visibleRows = expandedAllRows ? allRows : Array(allRows.prefix(maxWholeRows))

                let checkedHeading: String = {
                    if report.isAppsOnly { return "Ứng dụng" }
                    if report.totalCheckedCount != report.totalPlannedCount {
                        return "\(ViFormatters.formatCount(report.totalCheckedCount)) / \(ViFormatters.formatCount(report.totalPlannedCount)) mục đã kiểm tra"
                    }
                    return "\(ViFormatters.formatCount(report.totalCheckedCount)) mục đã kiểm tra"
                }()

                VStack(spacing: 0) {
                    HStack {
                        Text(checkedHeading)
                            .font(MoveLookFont.bold(14.5))
                            .foregroundStyle(MoveLookColors.textPrimary)
                        Spacer()
                        if expandedAllRows || canCollapse {
                            Button(action: onToggleExpandAll) {
                                Text(expandedAllRows ? "Thu gọn" : "Tất cả (\(allRows.count))")
                                    .font(MoveLookFont.bold(14))
                                    .foregroundStyle(MoveLookColors.reportBlue)
                                    .frame(minHeight: headerHeight)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(height: headerHeight)

                    if expandedAllRows {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(visibleRows.enumerated()), id: \.element.id) { idx, row in
                                    ReportCategoryRowButton(row: row, rowHeight: rowHeight, showTopDivider: idx > 0) {
                                        onOpenCategory(row.category)
                                    }
                                }
                            }
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleRows.enumerated()), id: \.element.id) { idx, row in
                                ReportCategoryRowButton(row: row, rowHeight: rowHeight, showTopDivider: idx > 0) {
                                    onOpenCategory(row.category)
                                }
                            }
                        }
                    }
                }
            }

            // Fixed Report Footer (#C8DAEB divider + "Việc cần làm"/"Thông tin thêm" + "Xong")
            VStack(spacing: 10) {
                Rectangle()
                    .fill(MoveLookColors.reportFootRule)
                    .frame(height: 1)

                Button(action: onOpenFollowUps) {
                    HStack(spacing: 9) {
                        Text(report.pendingFollowUpCount > 0 ? "Việc cần làm" : "Thông tin thêm")
                            .font(MoveLookFont.bold(14))
                            .foregroundStyle(MoveLookColors.textPrimary)
                        Spacer()
                        if report.pendingFollowUpCount > 0 {
                            Text("\(report.pendingFollowUpCount)")
                                .font(MoveLookFont.bold(14))
                                .monospacedDigit()
                                .foregroundStyle(MoveLookColors.reportBlue)
                        }
                        MoveLookIcon(name: "next", size: 16)
                    }
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if report.hasRecoverableBlock {
                    PrimaryActionButton(label: "Tiếp tục xử lý", metrics: metrics, action: onContinueProcessing)
                    PlainActionButton(label: "Đóng báo cáo", metrics: metrics, action: onDone)
                } else {
                    PrimaryActionButton(label: "Xong", metrics: metrics, action: onDone)
                }
            }
        }
    }
}

private struct ReportCategoryRowButton: View {
    let row: IOSReportCategoryRow
    let rowHeight: CGFloat
    let showTopDivider: Bool
    let onTap: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if showTopDivider {
                Rectangle().fill(MoveLookColors.lineDivider).frame(height: 1)
            }
            Button(action: onTap) {
                HStack(spacing: 10) {
                    MoveLookIcon(name: row.category.iconName, size: 20)
                    Text(row.category.reportTitleVi)
                        .font(MoveLookFont.bold(14))
                        .foregroundStyle(MoveLookColors.textPrimary)
                    Spacer()
                    Text(row.rightAmountLabel)
                        .font(MoveLookFont.regular(13))
                        .foregroundStyle(row.isComplete ? MoveLookColors.reportSub : MoveLookColors.dangerText)
                    Text(row.isComplete
                         ? ViFormatters.formatCount(row.okCount)
                         : "\(ViFormatters.formatCount(row.okCount))/\(ViFormatters.formatCount(row.totalCount))")
                        .font(MoveLookFont.bold(13.5))
                        .monospacedDigit()
                        .foregroundStyle(MoveLookColors.textPrimary)
                    MoveLookIcon(name: "next", size: 15)
                }
                .frame(height: rowHeight - (showTopDivider ? 1 : 0))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private struct ReportStatCol: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(MoveLookFont.bold(18))
                .tracking(-0.5)
                .monospacedDigit()
                .foregroundStyle(MoveLookColors.textPrimary)
            Text(label)
                .font(MoveLookFont.regular(12))
                .foregroundStyle(MoveLookColors.reportSub)
        }
        .frame(maxWidth: .infinity)
    }
}
