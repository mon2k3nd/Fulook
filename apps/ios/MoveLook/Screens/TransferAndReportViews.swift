import SwiftUI
import SessionCore

public struct LiveTransferScreenView: View {
    @ObservedObject public var coordinator: IOSSessionCoordinator
    public let metrics: MoveLookMetrics

    public var body: some View {
        VStack(spacing: 0) {
            DeviceLabelTopBar(
                peerName: coordinator.peerName.isEmpty ? "Galaxy S24" : coordinator.peerName,
                metrics: metrics,
                onHelp: { coordinator.activeSheet = .help }
            )

            Spacer()

            VStack(spacing: 6) {
                Text("\(coordinator.progressPercent)%")
                    .font(MoveLookFont.bold(metrics.bigPercentSize))
                    .tracking(-0.05 * metrics.bigPercentSize)
                    .monospacedDigit()
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(coordinator.transferTitle)
                    .font(MoveLookFont.bold(metrics.h2Size * 0.84))
                    .foregroundStyle(MoveLookColors.textPrimary)

                Text(coordinator.transferSpeedEta)
                    .font(MoveLookFont.regular(metrics.baseFont))
                    .foregroundStyle(MoveLookColors.textSecondary)
            }

            TransferField(
                isHome: false,
                isPaused: coordinator.isPaused
            )
            .frame(height: 0.27 * metrics.height)
            .padding(.vertical, 12)

            // Thin linear progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(MoveLookColors.progressTrack)
                        .frame(height: 8)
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
                            width: max(8, geo.size.width * CGFloat(coordinator.progressPercent) / 100.0),
                            height: 8
                        )
                }
            }
            .frame(height: 8)

            if !coordinator.transferDetail.isEmpty {
                Text(coordinator.transferDetail)
                    .font(MoveLookFont.regular(metrics.smallFont))
                    .foregroundStyle(MoveLookColors.textMuted)
                    .padding(.top, 10)
            }

            Spacer()

            VStack(spacing: 8) {
                SecondaryActionButton(
                    label: coordinator.isPaused ? "Tiếp tục" : "Tạm dừng",
                    metrics: metrics
                ) {
                    coordinator.isPaused.toggle()
                }
                PlainActionButton(label: "Hủy phiên", metrics: metrics, isDanger: true) {
                    coordinator.activeSheet = .cancelConfirm
                }
            }
        }
    }
}

/// Locked V31 Receiver Report Screen (`reference/MoveLook-Report-V31.html`) in SwiftUI.
/// Strictly whole-row fitting (`resize30` equivalent via GeometryReader) — zero half-cut rows.
public struct ReceiverReportV31View: View {
    public let report: IOSReportModel
    public let metrics: MoveLookMetrics
    public let onOpenDetails: () -> Void
    public let onOpenFollowUps: () -> Void
    public let onDone: () -> Void

    public var body: some View {
        VStack(spacing: 0) {
            ReportTopBar(metrics: metrics, onDetails: onOpenDetails)

            // Hero header: transparent animated 500ms check + headline + meta
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    if report.isComplete {
                        AnimatedCheckGlyph(size: 26)
                    } else {
                        MoveLookIcon(name: "alert", size: 24)
                    }
                    Text(report.headline)
                        .font(MoveLookFont.bold(metrics.isCompact ? 22 : 25))
                        .tracking(-0.85)
                        .foregroundStyle(MoveLookColors.textPrimary)
                }

                Text("Từ \(report.senderName) · \(report.durationText)")
                    .font(MoveLookFont.regular(13))
                    .foregroundStyle(MoveLookColors.reportMeta)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .padding(.bottom, 12)

            // 3-column summary stats without card boxes
            HStack(spacing: 0) {
                ReportStatCol(
                    value: ViFormatters.formatReportAmountMb(report.newSavedSizeMb),
                    label: "Dung lượng mới"
                )
                ReportStatCol(
                    value: "\(ViFormatters.formatCount(report.totalCheckedCount))/\(ViFormatters.formatCount(report.totalPlannedCount))",
                    label: "Đã kiểm tra"
                )
                ReportStatCol(
                    value: ViFormatters.formatCount(report.existingCount),
                    label: "Đã có sẵn"
                )
            }
            .padding(.bottom, 12)

            // 10pt Storage bar30 + legend30
            if !report.storageSegments.isEmpty {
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
                .padding(.bottom, 8)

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
                .padding(.bottom, 10)
            }

            Rectangle()
                .fill(MoveLookColors.reportRule)
                .frame(height: 1)

            // Whole-row category fitting (never clips a row in half)
            GeometryReader { listGeo in
                let rowHeight: CGFloat = metrics.isCompact ? 34 : 38
                let maxWholeRows = max(1, Int(floor(listGeo.size.height / rowHeight)))
                let allRows = report.categoryRows
                let visibleCount = allRows.count <= maxWholeRows ? allRows.count : max(1, maxWholeRows - 1)
                let visibleRows = Array(allRows.prefix(visibleCount))
                let overflowCount = allRows.count - visibleCount

                VStack(spacing: 0) {
                    ForEach(visibleRows) { row in
                        HStack(spacing: 10) {
                            MoveLookIcon(name: row.category.iconName, size: 19)
                            Text(row.category.reportTitleVi)
                                .font(MoveLookFont.bold(14))
                                .foregroundStyle(MoveLookColors.textPrimary)
                            Text("\(ViFormatters.formatCount(row.okCount))/\(ViFormatters.formatCount(row.totalCount))")
                                .font(MoveLookFont.regular(13))
                                .foregroundStyle(MoveLookColors.reportCount)
                            Spacer()
                            Text(row.rightAmountLabel)
                                .font(MoveLookFont.bold(13.5))
                                .foregroundStyle(MoveLookColors.textPrimary)
                        }
                        .frame(height: rowHeight)
                    }

                    if overflowCount > 0 {
                        Button(action: onOpenDetails) {
                            HStack {
                                Text("Xem thêm \(overflowCount) nhóm dữ liệu")
                                    .font(MoveLookFont.bold(13.5))
                                    .foregroundStyle(MoveLookColors.reportBlue)
                                Spacer()
                                MoveLookIcon(name: "next", size: 16)
                            }
                            .frame(height: rowHeight)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Report Footer (#C8DAEB divider + "Việc cần làm" + "Xong")
            VStack(spacing: 10) {
                Rectangle()
                    .fill(MoveLookColors.reportFootRule)
                    .frame(height: 1)

                if !report.followUpTasks.isEmpty {
                    Button(action: onOpenFollowUps) {
                        HStack {
                            Text("Việc cần làm")
                                .font(MoveLookFont.bold(14))
                                .foregroundStyle(MoveLookColors.textPrimary)
                            Spacer()
                            Text("\(report.followUpTasks.filter { !$0.markedDone }.count)")
                                .font(MoveLookFont.bold(13.5))
                                .foregroundStyle(MoveLookColors.reportBlue)
                            MoveLookIcon(name: "next", size: 16)
                        }
                        .frame(height: 36)
                    }
                    .buttonStyle(.plain)
                }

                PrimaryActionButton(label: "Xong", metrics: metrics, action: onDone)
            }
        }
    }
}

private struct ReportStatCol: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(MoveLookFont.bold(18))
                .tracking(-0.5)
                .monospacedDigit()
                .foregroundStyle(MoveLookColors.textPrimary)
            Text(label)
                .font(MoveLookFont.regular(12))
                .foregroundStyle(MoveLookColors.reportSub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
