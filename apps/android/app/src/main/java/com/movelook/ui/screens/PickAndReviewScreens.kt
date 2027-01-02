package com.movelook.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.movelook.core.model.*
import com.movelook.ui.components.*
import com.movelook.ui.theme.CssText
import com.movelook.ui.theme.MoveLookColors
import com.movelook.ui.theme.MoveLookMetrics
import com.movelook.ui.theme.v31TextStyle

@Composable
fun PickDataScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onBackClick: () -> Unit,
    onHelpClick: () -> Unit,
    onSelectPreset: (DataPreset) -> Unit,
    onOpenLimitationsClick: () -> Unit,
    onContinueClick: () -> Unit,
) {
    val etaPart = state.estimatedSeconds?.let { " · Khoảng ${ViFormatters.formatDurationSeconds(it)}" } ?: ""
    val basicCategoriesLabel = state.categories
        .filter { it.category.basicIncluded && !it.permissionSkipped && it.totalCount > 0 }
        .joinToString(" · ") { it.category.titleVi }
        .ifBlank { "Không có dữ liệu" }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                top = metrics.padTopNormal.dp,
                bottom = metrics.padBottomNormal.dp,
                start = metrics.padHNormal.dp,
                end = metrics.padHNormal.dp,
            ),
    ) {
        NavTopBar(
            title = "Máy nhận",
            metrics = metrics,
            onBackClick = onBackClick,
            onHelpClick = onHelpClick,
        )

        Spacer(modifier = Modifier.height(metrics.pageTitleMarginTop.dp))
        CssText(
            text = "Chọn dữ liệu",
            modifier = Modifier
                .v31Measured("h1-1")
                .fillMaxWidth(),
            style = v31TextStyle(
                fontSizeSp = metrics.pageTitleFont.sp,
                weight = FontWeight.Bold,
                lineHeightSp = metrics.pageTitleLineHeight.sp,
                letterSpacingSp = metrics.pageTitleTracking.sp,
            ),
        )
        Spacer(modifier = Modifier.height(metrics.pageTitleMarginBottom.dp))

        Spacer(modifier = Modifier.height(metrics.totalMarginTop.dp))
        CssText(
            text = ViFormatters.formatMb(state.selectedTotalSizeMb),
            modifier = Modifier
                .v31Measured("total-1")
                .fillMaxWidth(),
            style = v31TextStyle(
                fontSizeSp = metrics.totalFont.sp,
                weight = FontWeight.Bold,
                lineHeightSp = metrics.totalLineHeight.sp,
                letterSpacingSp = metrics.totalTracking.sp,
            ),
        )

        CssText(
            text = "${ViFormatters.formatCount(state.selectedItemCount)} mục$etaPart",
            style = v31TextStyle(
                fontSizeSp = metrics.baseFont.sp,
                lineHeightSp = metrics.bodyLineHeight.sp,
                letterSpacingSp = metrics.baseTracking.sp,
                color = MoveLookColors.TextSecondary,
            ),
        )

        BlockedItemsLinkRow(
            metrics = metrics,
            onClick = onOpenLimitationsClick,
        )

        Spacer(modifier = Modifier.weight(1f))

        ChoiceCard(
            title = "Chuyển hết",
            subtitle = "Tất cả mục có thể chuyển",
            selected = state.preset == DataPreset.All,
            isNavigationCard = false,
            metrics = metrics,
            choiceMeasureKey = "choice-1",
            tickMeasureKey = "tick-1",
            onClick = { onSelectPreset(DataPreset.All) },
        )
        ChoiceCard(
            title = "Cơ bản",
            subtitle = basicCategoriesLabel,
            selected = state.preset == DataPreset.Basic,
            isNavigationCard = false,
            metrics = metrics,
            choiceMeasureKey = "choice-2",
            tickMeasureKey = "tick-2",
            onClick = { onSelectPreset(DataPreset.Basic) },
        )
        ChoiceCard(
            title = "Tùy chọn",
            subtitle = "Chọn từng mục",
            selected = state.preset == DataPreset.Custom,
            isNavigationCard = true,
            metrics = metrics,
            choiceMeasureKey = "choice-3",
            tickMeasureKey = null,
            onClick = { onSelectPreset(DataPreset.Custom) },
        )

        Spacer(modifier = Modifier.weight(1f))

        val hasAnySelection = state.selectedItemCount > 0 || state.selectedAppCount > 0
        PageFooter(metrics = metrics) {
            PrimaryAction(
                label = if (hasAnySelection) "Tiếp tục" else "Chọn dữ liệu khác",
                metrics = metrics,
                onClick = {
                    if (hasAnySelection) onContinueClick() else onSelectPreset(DataPreset.Custom)
                },
            )
        }
    }
}

@Composable
private fun BlockedItemsLinkRow(
    metrics: MoveLookMetrics,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .padding(vertical = 8.dp)
            .fillMaxWidth()
            .heightIn(min = 44.dp)
            .v31Clickable(onClick = onClick),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        MoveLookIcon(name = "phone", size = 22.dp)
        Text(
            text = "Mục cần lưu ý",
            modifier = Modifier.weight(1f),
            style = v31TextStyle(
                fontSizeSp = (metrics.baseFont * 0.96f).sp,
                weight = FontWeight.Bold,
            ),
        )
        MoveLookIcon(name = "next", size = 17.dp)
    }
}

@Composable
fun CustomSelectionScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onBackClick: () -> Unit,
    onHelpClick: () -> Unit,
    onSelectTab: (CustomTab) -> Unit,
    onToggleSelectAll: () -> Unit,
    onOpenCategory: (Int) -> Unit,
    onToggleCategory: (DataCategory) -> Unit,
    onToggleAccount: (Int) -> Unit,
    onExplainLimitation: (Int) -> Unit,
    onContinueClick: () -> Unit,
) {
    val limitations = remember(state.senderPlatform, state.receiverPlatform) {
        LimitationsCatalog.buildForPair(state.senderPlatform, state.receiverPlatform)
    }
    val scrollState = rememberScrollState()
    val allSelected = state.categories.all { it.permissionSkipped || it.selectedCount == it.totalCount } &&
        state.accounts.all { it.selected }

    val appsPart = if (state.selectedAppCount > 0) " · ${state.selectedAppCount} ứng dụng" else ""
    val countsLabel = "${ViFormatters.formatCount(state.selectedItemCount)} mục$appsPart · ${ViFormatters.formatMb(state.selectedTotalSizeMb)}"

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                top = metrics.padTopNormal.dp,
                bottom = metrics.padBottomNormal.dp,
                start = metrics.padHNormal.dp,
                end = metrics.padHNormal.dp,
            ),
    ) {
        NavTopBar(
            title = "Máy nhận",
            metrics = metrics,
            onBackClick = onBackClick,
            onHelpClick = onHelpClick,
        )

        Spacer(modifier = Modifier.height(metrics.customTitleMarginTop.dp))
        CssText(
            text = "Tùy chọn",
            modifier = Modifier
                .v31Measured("h1-1")
                .fillMaxWidth(),
            style = v31TextStyle(
                fontSizeSp = metrics.pageTitleFont.sp,
                weight = FontWeight.Bold,
                lineHeightSp = metrics.pageTitleLineHeight.sp,
                letterSpacingSp = metrics.pageTitleTracking.sp,
            ),
        )
        Spacer(modifier = Modifier.height(metrics.pageTitleMarginBottom.dp))

        // .line25 summary + Select All button (height 38dp)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(38.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = countsLabel,
                style = v31TextStyle(
                    fontSizeSp = (metrics.baseFont * 0.93f).sp,
                    color = MoveLookColors.TextSecondary,
                ),
            )
            if (state.customTab != CustomTab.Attention) {
                Box(
                    modifier = Modifier
                        .height(38.dp)
                        .v31Clickable(onClick = onToggleSelectAll),
                    contentAlignment = Alignment.CenterEnd,
                ) {
                    Text(
                        text = if (allSelected) "Bỏ chọn hết" else "Chọn tất cả",
                        style = v31TextStyle(
                            fontSizeSp = (metrics.baseFont * 0.93f).sp,
                            weight = FontWeight.Bold,
                            color = MoveLookColors.BlueLink,
                        ),
                    )
                }
            }
        }

        // .tabs25 segmented tabs (margin: 12dp top, 6dp bottom, height 48dp)
        Spacer(modifier = Modifier.height(12.dp))
        Row(
            modifier = Modifier
                .v31Measured("tabs25-1")
                .fillMaxWidth()
                .height(48.dp)
                .clip(RoundedCornerShape(17.dp))
                .background(MoveLookColors.TabsBg)
                .padding(4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val tabItems = listOf(
                Triple(CustomTab.All, "Tất cả", 1f),
                Triple(CustomTab.Transferable, "Có thể chuyển", 1.42f),
                Triple(CustomTab.Attention, "Cần lưu ý", 1f),
            )
            tabItems.forEach { (tab, title, weight) ->
                val active = state.customTab == tab
                val tabShape = RoundedCornerShape(13.dp)
                Box(
                    modifier = Modifier
                        .weight(weight)
                        .height(40.dp)
                        .then(
                            if (active) {
                                Modifier
                                    .shadow(2.dp, tabShape, ambientColor = Color(0x12193263))
                                    .clip(tabShape)
                                    .background(Color.White)
                            } else {
                                Modifier.clip(tabShape)
                            }
                        )
                        .v31Clickable(onClick = { onSelectTab(tab) }),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = title,
                        style = v31TextStyle(
                            fontSizeSp = (metrics.baseFont * 0.88f).sp,
                            weight = FontWeight.Bold,
                            color = if (active) MoveLookColors.TabsOnText else MoveLookColors.TabsText,
                        ),
                    )
                }
            }
        }
        Spacer(modifier = Modifier.height(6.dp))

        // Scrollable list (.scroll.options25)
        val showEligible = state.customTab != CustomTab.Attention
        val showBlocked = state.customTab != CustomTab.Transferable
        val catByIndex = state.categories.associateBy { it.category.index }

        Column(
            modifier = Modifier
                .v31Measured("scroll-1")
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(scrollState)
                .padding(bottom = 14.dp),
        ) {
            var selectRowIdx = 0
            var blockedRowIdx = 0
            var kindIdx = 0
            var tickIdx = 0

            if (showEligible) {
                for (i in 0..4) {
                    val grp = catByIndex[i] ?: continue
                    selectRowIdx++
                    kindIdx++
                    tickIdx++
                    EligibleGroupRow(
                        group = grp,
                        metrics = metrics,
                        rowMeasureKey = "selectRow25-$selectRowIdx",
                        kindMeasureKey = "kind23-$kindIdx",
                        tickMeasureKey = "tick-$tickIdx",
                        onOpenGroup = { onOpenCategory(i) },
                        onToggleGroup = { onToggleCategory(grp.category) },
                    )
                }
            }
            if (showBlocked && limitations.isNotEmpty()) {
                blockedRowIdx++
                kindIdx++
                LockedLimitationRow(
                    limitation = limitations[0],
                    metrics = metrics,
                    iconBoxSize = 38.dp,
                    rowMeasureKey = "blocked25-$blockedRowIdx",
                    kindMeasureKey = "kind23-$kindIdx",
                    onExplainClick = { onExplainLimitation(0) },
                )
            }
            if (showEligible) {
                for (i in 5..9) {
                    val grp = catByIndex[i] ?: continue
                    selectRowIdx++
                    kindIdx++
                    tickIdx++
                    EligibleGroupRow(
                        group = grp,
                        metrics = metrics,
                        rowMeasureKey = "selectRow25-$selectRowIdx",
                        kindMeasureKey = "kind23-$kindIdx",
                        tickMeasureKey = "tick-$tickIdx",
                        onOpenGroup = { onOpenCategory(i) },
                        onToggleGroup = { onToggleCategory(grp.category) },
                    )
                }
                if (state.accounts.isNotEmpty()) {
                    Spacer(modifier = Modifier.height(16.dp))
                    Text(
                        text = "Tài khoản cần xác nhận",
                        style = v31TextStyle(
                            fontSizeSp = (metrics.baseFont * 0.96f).sp,
                            weight = FontWeight.Bold,
                            color = Color(0xFF25558C),
                        ),
                    )
                    Spacer(modifier = Modifier.height(2.dp))
                    state.accounts.forEachIndexed { aIdx, acct ->
                        tickIdx++
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 58.dp)
                                .v31Clickable(onClick = { onToggleAccount(aIdx) })
                                .padding(vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = acct.label,
                                    style = v31TextStyle(
                                        fontSizeSp = metrics.baseFont.sp,
                                        weight = FontWeight.Bold,
                                    ),
                                )
                                Text(
                                    text = "Xác nhận trên máy gửi",
                                    style = v31TextStyle(
                                        fontSizeSp = metrics.smallFont.sp,
                                        color = MoveLookColors.TextSecondary,
                                    ),
                                )
                            }
                            TriStateTick(
                                state = if (acct.selected) ToggleableState.On else ToggleableState.Off,
                                measureKey = "tick-$tickIdx",
                            )
                        }
                        SectionRule()
                    }
                }
            }
            if (showBlocked && limitations.size > 1) {
                limitations.drop(1).forEach { lim ->
                    blockedRowIdx++
                    kindIdx++
                    LockedLimitationRow(
                        limitation = lim,
                        metrics = metrics,
                        iconBoxSize = 38.dp,
                        rowMeasureKey = "blocked25-$blockedRowIdx",
                        kindMeasureKey = "kind23-$kindIdx",
                        onExplainClick = { onExplainLimitation(lim.index) },
                    )
                }
            }
        }

        val canProceed = state.selectedItemCount > 0 || state.selectedAppCount > 0
        PageFooter(metrics = metrics, hasScrollDivider = true) {
            if (canProceed) {
                PrimaryAction(
                    label = "Tiếp tục",
                    metrics = metrics,
                    onClick = onContinueClick,
                )
            } else {
                Text(
                    text = "Chọn ít nhất một nhóm dữ liệu",
                    modifier = Modifier.fillMaxWidth(),
                    textAlign = TextAlign.Center,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        color = MoveLookColors.TextSecondary,
                    ),
                )
            }
        }
    }
}

@Composable
private fun EligibleGroupRow(
    group: CategoryGroupSummary,
    metrics: MoveLookMetrics,
    rowMeasureKey: String,
    kindMeasureKey: String,
    tickMeasureKey: String,
    onOpenGroup: () -> Unit,
    onToggleGroup: () -> Unit,
) {
    val toggleState = when {
        group.selectedCount <= 0 -> ToggleableState.Off
        group.selectedCount >= group.totalCount -> ToggleableState.On
        else -> ToggleableState.Indeterminate
    }
    val extraSuffix = when (group.category) {
        DataCategory.Apps -> " · Tìm bản phù hợp"
        DataCategory.Wallpaper -> " · Chỉ tệp ảnh"
        else -> ""
    }
    val desc = "${ViFormatters.formatCount(group.selectedCount)} / ${ViFormatters.formatCount(group.totalCount)}$extraSuffix"

    Box(
        modifier = Modifier
            .v31Measured(rowMeasureKey)
            .fillMaxWidth()
            .height(66.dp),
        contentAlignment = Alignment.CenterStart,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(65.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .heightIn(min = 48.dp)
                    .v31Clickable(contentDescriptionText = group.category.titleVi, onClick = onOpenGroup),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .v31Measured(kindMeasureKey)
                        .size(38.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    MoveLookIcon(name = group.category.iconName, size = 24.dp)
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = group.category.titleVi,
                        style = v31TextStyle(
                            fontSizeSp = metrics.baseFont.sp,
                            weight = FontWeight.Bold,
                        ),
                    )
                    Spacer(modifier = Modifier.height(3.dp))
                    CssText(
                        text = desc,
                        style = v31TextStyle(
                            fontSizeSp = metrics.smallFont.sp,
                            lineHeightSp = (metrics.smallFont * 1.55f).sp,
                            color = MoveLookColors.TextSecondary,
                        ),
                    )
                }
                MoveLookIcon(name = "next", size = 16.dp)
            }

            // Separate 44x48 tri-state checkbox button (docs/01-USER-FLOW.md & MoveLook-Native-UI-V31.md)
            Box(
                modifier = Modifier
                    .size(width = 44.dp, height = 48.dp)
                    .semantics { this.toggleableState = toggleState }
                    .v31Clickable(
                        role = Role.Checkbox,
                        contentDescriptionText = "Chọn hoặc bỏ ${group.category.titleVi}",
                        onClick = onToggleGroup,
                    ),
                contentAlignment = Alignment.Center,
            ) {
                TriStateTick(state = toggleState, measureKey = tickMeasureKey)
            }
        }
        SectionRule(modifier = Modifier.align(Alignment.BottomCenter))
    }
}

@Composable
fun LockedLimitationRow(
    limitation: LimitationNotice,
    metrics: MoveLookMetrics,
    iconBoxSize: Dp,
    rowMeasureKey: String,
    kindMeasureKey: String,
    onExplainClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .v31Measured(rowMeasureKey)
            .fillMaxWidth()
            .heightIn(min = 66.dp),
        contentAlignment = Alignment.CenterStart,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(bottom = 1.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .padding(vertical = 9.dp)
                    .alpha(0.6f),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .v31Measured(kindMeasureKey)
                        .size(iconBoxSize),
                    contentAlignment = Alignment.Center,
                ) {
                    MoveLookIcon(
                        name = limitation.iconName,
                        size = 24.dp,
                        tone = IconTone.Disabled,
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = limitation.title,
                        style = v31TextStyle(
                            fontSizeSp = metrics.baseFont.sp,
                            weight = FontWeight.Bold,
                            color = Color(0xFF455670),
                        ),
                    )
                    Spacer(modifier = Modifier.height(3.dp))
                    CssText(
                        text = limitation.shortWhy,
                        style = v31TextStyle(
                            fontSizeSp = metrics.smallFont.sp,
                            lineHeightSp = (metrics.smallFont * 1.55f).sp,
                            color = MoveLookColors.TextSecondary,
                        ),
                    )
                }
            }

            // Dedicated 44x48 tap target for "!" explanation button
            Box(
                modifier = Modifier
                    .size(width = 44.dp, height = 48.dp)
                    .v31Clickable(
                        contentDescriptionText = "Vì sao không thể chuyển ${limitation.title}?",
                        onClick = onExplainClick,
                    ),
                contentAlignment = Alignment.Center,
            ) {
                MoveLookIcon(name = "alert", size = 21.dp)
            }
        }
        SectionRule(modifier = Modifier.align(Alignment.BottomCenter))
    }
}

@Composable
fun CategoryItemsScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onBackClick: () -> Unit,
    onHelpClick: () -> Unit,
    onToggleAllInCategory: () -> Unit,
    onToggleSingleItem: (String) -> Unit,
    onExplainLimitation: (Int) -> Unit,
) {
    val category = DataCategory.fromIndex(state.activeCategoryIndex)
    val group = state.categories.firstOrNull { it.category == category }
    val items = group?.items.orEmpty()
    val allChecked = items.isNotEmpty() && items.all { it.selected }
    val limitations = remember(state.senderPlatform, state.receiverPlatform) {
        LimitationsCatalog.buildForPair(state.senderPlatform, state.receiverPlatform)
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                top = metrics.padTopNormal.dp,
                bottom = metrics.padBottomNormal.dp,
                start = metrics.padHNormal.dp,
                end = metrics.padHNormal.dp,
            ),
    ) {
        NavTopBar(
            title = "Tùy chọn",
            metrics = metrics,
            onBackClick = onBackClick,
            onHelpClick = onHelpClick,
        )

        Spacer(modifier = Modifier.height(metrics.pageTitleMarginTop.dp))
        CssText(
            text = category.titleVi,
            modifier = Modifier
                .v31Measured("h1-1")
                .fillMaxWidth(),
            style = v31TextStyle(
                fontSizeSp = metrics.pageTitleFont.sp,
                weight = FontWeight.Bold,
                lineHeightSp = metrics.pageTitleLineHeight.sp,
                letterSpacingSp = metrics.pageTitleTracking.sp,
            ),
        )
        Spacer(modifier = Modifier.height(metrics.pageTitleMarginBottom.dp))

        PlainAction(
            label = if (allChecked) "Bỏ chọn hết" else "Chọn tất cả",
            metrics = metrics,
            measureKey = "plain-1",
            onClick = onToggleAllInCategory,
        )

        LazyColumn(
            modifier = Modifier
                .v31Measured("scroll-1")
                .weight(1f)
                .fillMaxWidth(),
            contentPadding = PaddingValues(bottom = 14.dp),
        ) {
            if (category == DataCategory.Apps && limitations.size > 12) {
                item(key = "lim_12") {
                    LockedLimitationRow(
                        limitation = limitations[12],
                        metrics = metrics,
                        iconBoxSize = (0.114f * metrics.w).dp,
                        rowMeasureKey = "blocked25-1",
                        kindMeasureKey = "kind23-1",
                        onExplainClick = { onExplainLimitation(12) },
                    )
                }
            } else if (category == DataCategory.Videos && limitations.size > 13) {
                item(key = "lim_13") {
                    LockedLimitationRow(
                        limitation = limitations[13],
                        metrics = metrics,
                        iconBoxSize = (0.114f * metrics.w).dp,
                        rowMeasureKey = "blocked25-1",
                        kindMeasureKey = "kind23-1",
                        onExplainClick = { onExplainLimitation(13) },
                    )
                }
            }

            itemsIndexed(items, key = { _, item -> item.id }) { idx, item ->
                val isLast = idx == items.lastIndex
                val innerRowHeight = if (metrics.isShort637) (if (isLast) 44.dp else 43.dp) else 54.dp
                Column(
                    modifier = Modifier
                        .v31Measured("row-${idx + 1}")
                        .fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(innerRowHeight)
                            .v31Clickable(onClick = { onToggleSingleItem(item.id) }),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = item.displayName,
                            modifier = Modifier.weight(1f),
                            style = v31TextStyle(
                                fontSizeSp = metrics.baseFont.sp,
                                weight = FontWeight.Bold,
                            ),
                        )
                        TriStateTick(
                            state = if (item.selected) ToggleableState.On else ToggleableState.Off,
                            measureKey = "tick-${idx + 1}",
                        )
                    }
                    if (!isLast) {
                        SectionRule()
                    }
                }
            }
        }

        PageFooter(metrics = metrics, hasScrollDivider = true) {
            PrimaryAction(
                label = "Xong",
                metrics = metrics,
                onClick = onBackClick,
            )
        }
    }
}

@Composable
fun ReviewBeforeTransferScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onBackClick: () -> Unit,
    onHelpClick: () -> Unit,
    onOpenLimitationsClick: () -> Unit,
    onEditAccountsClick: () -> Unit,
    onStartTransferClick: () -> Unit,
) {
    val scrollState = rememberScrollState()
    val etaPart = state.estimatedSeconds?.let { " · Khoảng ${ViFormatters.formatDurationSeconds(it)}" } ?: ""
    val topSummary = if (state.selectedItemCount > 0) {
        "${ViFormatters.formatCount(state.selectedItemCount)} mục · ${ViFormatters.formatMb(state.selectedTotalSizeMb)}$etaPart"
    } else {
        "${state.selectedAppCount} ứng dụng"
    }

    val diffNotice = buildString {
        if (state.senderPlatform != state.receiverPlatform) {
            append("Một số thư mục sẽ đổi. ")
        }
        if (state.selectedAppCount > 0) {
            append("Bạn cần duyệt cài ứng dụng và tự xếp lại biểu tượng. ")
        }
        if (state.categories.any { it.category == DataCategory.Wallpaper && it.selectedCount > 0 }) {
            append("Hình nền được lưu thành ảnh.")
        }
    }.trim()

    val selectedAccounts = state.accounts.filter { it.selected }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                top = metrics.padTopNormal.dp,
                bottom = metrics.padBottomNormal.dp,
                start = metrics.padHNormal.dp,
                end = metrics.padHNormal.dp,
            ),
    ) {
        NavTopBar(
            title = "Máy nhận",
            metrics = metrics,
            onBackClick = onBackClick,
            onHelpClick = onHelpClick,
        )

        Spacer(modifier = Modifier.height(metrics.pageTitleMarginTop.dp))
        CssText(
            text = "Trước khi chuyển",
            modifier = Modifier
                .v31Measured("h1-1")
                .fillMaxWidth(),
            style = v31TextStyle(
                fontSizeSp = metrics.pageTitleFont.sp,
                weight = FontWeight.Bold,
                lineHeightSp = metrics.pageTitleLineHeight.sp,
                letterSpacingSp = metrics.pageTitleTracking.sp,
            ),
        )
        Spacer(modifier = Modifier.height(metrics.pageTitleMarginBottom.dp))

        CssText(
            text = topSummary,
            style = v31TextStyle(
                fontSizeSp = metrics.baseFont.sp,
                lineHeightSp = metrics.bodyLineHeight.sp,
                letterSpacingSp = metrics.baseTracking.sp,
                color = MoveLookColors.TextSecondary,
            ),
        )

        Column(
            modifier = Modifier
                .v31Measured("scroll-1")
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(scrollState)
                .padding(bottom = 14.dp),
        ) {
            if (state.insufficientStorageShortfallMb > 0.0) {
                Column(
                    modifier = Modifier
                        .padding(vertical = 8.dp)
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(17.dp))
                        .background(Color(0xFFFFF1EF))
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                ) {
                    Text(
                        text = "Thiếu ${ViFormatters.formatMb(state.insufficientStorageShortfallMb)}",
                        style = v31TextStyle(
                            fontSizeSp = metrics.baseFont.sp,
                            weight = FontWeight.Bold,
                            color = MoveLookColors.DangerText,
                        ),
                    )
                    Text(
                        text = "Cần thêm dung lượng cho tệp và vùng lưu tạm.",
                        style = v31TextStyle(
                            fontSizeSp = metrics.smallFont.sp,
                            color = MoveLookColors.TextSecondary,
                        ),
                    )
                }
            }

            if (diffNotice.isNotEmpty()) {
                CssText(
                    text = diffNotice,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        lineHeightSp = metrics.bodyLineHeight.sp,
                        letterSpacingSp = metrics.baseTracking.sp,
                        color = MoveLookColors.TextSecondary,
                    ),
                )
            }

            if (state.selectedItemCount > 0) {
                Spacer(modifier = Modifier.height(8.dp))
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(19.dp))
                        .background(MoveLookColors.PlanCardBg)
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                ) {
                    Text(
                        text = "${ViFormatters.formatMb(state.transferNeededSizeMb)} cần truyền",
                        style = v31TextStyle(
                            fontSizeSp = metrics.baseFont.sp,
                            weight = FontWeight.Bold,
                        ),
                    )
                    Spacer(modifier = Modifier.height(3.dp))
                    val dupLine = if (state.duplicateCount > 0) {
                        "${ViFormatters.formatCount(state.duplicateCount)} bản trùng đã có · Giảm ${ViFormatters.formatMb(state.duplicateSavedSizeMb)}"
                    } else {
                        "Không có bản trùng trong lựa chọn"
                    }
                    CssText(
                        text = dupLine,
                        style = v31TextStyle(
                            fontSizeSp = metrics.smallFont.sp,
                            lineHeightSp = (metrics.smallFont * 1.55f).sp,
                            color = MoveLookColors.TextSecondary,
                        ),
                    )
                    if (state.priorityGroupsSummary.isNotBlank()) {
                        Spacer(modifier = Modifier.height(3.dp))
                        CssText(
                            text = "Ưu tiên ${state.priorityGroupsSummary}",
                            style = v31TextStyle(
                                fontSizeSp = metrics.smallFont.sp,
                                lineHeightSp = (metrics.smallFont * 1.55f).sp,
                                color = MoveLookColors.TextSecondary,
                            ),
                        )
                    }
                }
            }

            BlockedItemsLinkRow(
                metrics = metrics,
                onClick = onOpenLimitationsClick,
            )

            if (selectedAccounts.isNotEmpty()) {
                // CSS margin: 8px 0 collapses with BlockedItemsLinkRow's 8dp bottom margin
                Column(
                    modifier = Modifier
                        .padding(bottom = 8.dp)
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(17.dp))
                        .background(MoveLookColors.ReviewCardBg)
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                ) {
                    Text(
                        text = "${selectedAccounts.size} tài khoản cần xác nhận",
                        style = v31TextStyle(
                            fontSizeSp = metrics.baseFont.sp,
                            weight = FontWeight.Bold,
                        ),
                    )
                    Spacer(modifier = Modifier.height(3.dp))
                    CssText(
                        text = selectedAccounts.joinToString(" • ") { it.label },
                        style = v31TextStyle(
                            fontSizeSp = metrics.smallFont.sp,
                            lineHeightSp = (metrics.smallFont * 1.55f).sp,
                            color = MoveLookColors.TextSecondary,
                        ),
                    )
                    PlainAction(
                        label = "Thay đổi",
                        metrics = metrics,
                        measureKey = "plain-1",
                        heightDp = 36.dp,
                        fontSizeSp = metrics.baseFont * 0.92f,
                        alignStart = true,
                        customColor = MoveLookColors.ReviewActionText,
                        onClick = onEditAccountsClick,
                    )
                }
            }

            val selectedGroups = state.categories.filter { it.selectedCount > 0 }
            val rowPadV = if (metrics.isShort637) 9.dp else 15.22.dp
            selectedGroups.forEachIndexed { idx, grp ->
                val isLast = idx == selectedGroups.lastIndex
                val dest = if (grp.category == DataCategory.Apps) {
                    "Đối chiếu · ${grp.category.destinationLabel(state.receiverPlatform)}"
                } else {
                    grp.category.destinationLabel(state.receiverPlatform)
                }
                Column(
                    modifier = Modifier
                        .v31Measured("row-${idx + 1}")
                        .fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = rowPadV),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier.size(44.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            MoveLookIcon(name = grp.category.iconName, size = 24.dp)
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = grp.category.titleVi,
                                style = v31TextStyle(
                                    fontSizeSp = metrics.baseFont.sp,
                                ),
                            )
                            Spacer(modifier = Modifier.height(3.dp))
                            CssText(
                                text = dest,
                                style = v31TextStyle(
                                    fontSizeSp = metrics.smallFont.sp,
                                    lineHeightSp = (metrics.smallFont * 1.55f).sp,
                                    color = MoveLookColors.TextSecondary,
                                ),
                            )
                        }
                        Text(
                            text = ViFormatters.formatCount(grp.selectedCount),
                            style = v31TextStyle(
                                fontSizeSp = metrics.baseFont.sp,
                                weight = FontWeight.Bold,
                                tabularNums = true,
                            ),
                        )
                    }
                    if (!isLast) {
                        SectionRule()
                    }
                }
            }

            if (state.selectedAppCount > 0 || selectedAccounts.isNotEmpty()) {
                Spacer(modifier = Modifier.height(8.dp))
                Text(
                    text = "Bạn có thể cần đăng nhập lại.",
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        lineHeightSp = metrics.bodyLineHeight.sp,
                        color = MoveLookColors.TextSecondary,
                    ),
                )
            }
        }

        PageFooter(metrics = metrics, hasScrollDivider = true) {
            PrimaryAction(
                label = "Bắt đầu chuyển",
                metrics = metrics,
                onClick = onStartTransferClick,
            )
        }
    }
}

@Composable
fun AccountApprovalScreen(
    state: SessionUiState,
    metrics: MoveLookMetrics,
    onApproveClick: () -> Unit,
    onRejectClick: () -> Unit,
    onCancelSessionClick: () -> Unit,
) {
    val selectedAccounts = state.accounts.filter { it.selected }
    val total = state.activeAccountTotal.takeIf { it > 0 } ?: selectedAccounts.size.coerceAtLeast(1)
    val currentIdx = state.activeAccountIndex.coerceIn(0, (total - 1).coerceAtLeast(0))
    val acctLabel = selectedAccounts.getOrNull(currentIdx)?.label ?: "Google · Gmail"
    val isReceiver = state.role == DeviceRole.Receiver

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(
                top = metrics.padTopNormal.dp,
                bottom = metrics.padBottomNormal.dp,
                start = metrics.padHNormal.dp,
                end = metrics.padHNormal.dp,
            ),
    ) {
        Text(
            text = "Minh họa · ${currentIdx + 1} / $total",
            modifier = Modifier
                .padding(vertical = 12.dp)
                .fillMaxWidth(),
            textAlign = TextAlign.Center,
            style = v31TextStyle(
                fontSizeSp = (metrics.baseFont * 0.92f).sp,
                lineHeightSp = (metrics.baseFont * 0.92f * 1.45f).sp,
                color = Color(0xFF526B86),
            ),
        )

        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            if (isReceiver) {
                val linkSize = metrics.linkingSize.dp
                Box(
                    modifier = Modifier
                        .v31Measured("linking-1")
                        .size(linkSize),
                    contentAlignment = Alignment.Center,
                ) {
                    MoveLookMark(
                        size = linkSize,
                        animateWaitingLoop = true,
                        modifier = Modifier.v31Measured("mark-1"),
                    )
                }
                Spacer(
                    modifier = Modifier.height(
                        (metrics.linkingMarginBottom + 14f + if (metrics.isShort637) 0.02f * metrics.h else 0f).dp
                    )
                )
                CssText(
                    text = "Chờ máy gửi xác nhận",
                    modifier = Modifier.v31Measured("h1-1"),
                    textAlign = TextAlign.Center,
                    style = v31TextStyle(
                        fontSizeSp = metrics.pageTitleFont.sp,
                        weight = FontWeight.Bold,
                        lineHeightSp = metrics.pageTitleLineHeight.sp,
                        letterSpacingSp = metrics.pageTitleTracking.sp,
                    ),
                )
                Spacer(modifier = Modifier.height(14.dp))
                CssText(
                    text = "$acctLabel trên ${state.peerDeviceName}. Chưa bắt đầu chuyển dữ liệu.",
                    modifier = Modifier.v31Measured("p-1"),
                    textAlign = TextAlign.Center,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        lineHeightSp = metrics.bodyLineHeight.sp,
                        letterSpacingSp = metrics.baseTracking.sp,
                        color = MoveLookColors.TextSecondary,
                    ),
                )
            } else {
                Box(
                    modifier = Modifier
                        .v31Measured("badge25-1")
                        .size(88.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    MoveLookIcon(name = "user", size = 38.dp)
                }
                Spacer(modifier = Modifier.height((if (metrics.isShort637) 26f + 0.02f * metrics.h else 26f).dp))
                CssText(
                    text = "Xác nhận yêu cầu",
                    modifier = Modifier.v31Measured("h1-1"),
                    textAlign = TextAlign.Center,
                    style = v31TextStyle(
                        fontSizeSp = metrics.pageTitleFont.sp,
                        weight = FontWeight.Bold,
                        lineHeightSp = metrics.pageTitleLineHeight.sp,
                        letterSpacingSp = metrics.pageTitleTracking.sp,
                    ),
                )
                Spacer(modifier = Modifier.height(14.dp))
                CssText(
                    text = "$acctLabel · Máy nhận ${state.peerDeviceName}",
                    modifier = Modifier.v31Measured("p-1"),
                    textAlign = TextAlign.Center,
                    style = v31TextStyle(
                        fontSizeSp = metrics.baseFont.sp,
                        lineHeightSp = metrics.bodyLineHeight.sp,
                        letterSpacingSp = metrics.baseTracking.sp,
                        color = MoveLookColors.TextSecondary,
                    ),
                )
            }
        }

        if (!isReceiver) {
            Text(
                text = "Chỉ xác nhận yêu cầu của MoveLook. Máy nhận có thể cần đăng nhập lại.",
                modifier = Modifier
                    .padding(vertical = 12.dp)
                    .fillMaxWidth(),
                textAlign = TextAlign.Center,
                style = v31TextStyle(
                    fontSizeSp = (metrics.baseFont * 0.92f).sp,
                    lineHeightSp = (metrics.baseFont * 0.92f * 1.45f).sp,
                    color = Color(0xFF526B86),
                ),
            )
        }

        PageFooter(metrics = metrics) {
            if (isReceiver) {
                SecondaryAction(
                    label = "Mở máy gửi",
                    metrics = metrics,
                    onClick = {},
                )
                PlainAction(
                    label = "Hủy phiên",
                    metrics = metrics,
                    onClick = onCancelSessionClick,
                )
            } else {
                PrimaryAction(
                    label = "Xác nhận",
                    metrics = metrics,
                    onClick = onApproveClick,
                )
                SecondaryAction(
                    label = "Từ chối",
                    metrics = metrics,
                    onClick = onRejectClick,
                )
            }
        }
    }
}
