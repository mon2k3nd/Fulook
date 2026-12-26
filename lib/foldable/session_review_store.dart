import 'dart:io';

import 'package:flutter/foundation.dart';

import 'fold_layout_policy.dart';

/// Lifecycle status of a media item captured during the current camera session.
enum SessionMediaStatus {
  pending,
  saved,
  failed,
}

/// A single photo or video captured (or explicitly picked as a reference) in
/// the active Fulook camera session.
///
/// Every item owns its own immutable capture timestamp and location snapshot so
/// selecting an earlier item NEVER displays the live location of a newer shot.
@immutable
class SessionMediaItem {
  const SessionMediaItem({
    required this.id,
    required this.capturedAt,
    required this.status,
    this.filePath,
    this.previewBytes,
    this.isVideo = false,
    this.isDemo = false,
    this.locationTitle,
    this.locationSubtitle,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    this.videoDuration,
    this.errorMessage,
    this.isFavorite = false,
    this.isExternalReference = false,
    this.retryCallback,
  });

  /// Stable session-unique media ID (survives pending -> saved path changes,
  /// new captures, rotations, and fold/unfold transitions).
  final String id;

  final String? filePath;
  final Uint8List? previewBytes;
  final bool isVideo;
  final bool isDemo;
  final SessionMediaStatus status;
  final DateTime capturedAt;
  final String? locationTitle;
  final String? locationSubtitle;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final Duration? videoDuration;
  final String? errorMessage;
  final bool isFavorite;
  final bool isExternalReference;

  /// Optional retry action when [status] is [SessionMediaStatus.failed].
  final Future<bool> Function()? retryCallback;

  bool get isPending => status == SessionMediaStatus.pending;
  bool get isSaved => status == SessionMediaStatus.saved;
  bool get isFailed => status == SessionMediaStatus.failed;
  bool get canPin => !isVideo && (isSaved || isPending || isDemo);

  SessionMediaItem copyWith({
    String? filePath,
    Uint8List? previewBytes,
    bool? isVideo,
    bool? isDemo,
    SessionMediaStatus? status,
    DateTime? capturedAt,
    String? locationTitle,
    String? locationSubtitle,
    double? latitude,
    double? longitude,
    double? accuracyMeters,
    Duration? videoDuration,
    String? errorMessage,
    bool clearErrorMessage = false,
    bool? isFavorite,
    bool? isExternalReference,
    Future<bool> Function()? retryCallback,
    bool clearRetryCallback = false,
  }) {
    return SessionMediaItem(
      id: id,
      filePath: filePath ?? this.filePath,
      previewBytes: previewBytes ?? this.previewBytes,
      isVideo: isVideo ?? this.isVideo,
      isDemo: isDemo ?? this.isDemo,
      status: status ?? this.status,
      capturedAt: capturedAt ?? this.capturedAt,
      locationTitle: locationTitle ?? this.locationTitle,
      locationSubtitle: locationSubtitle ?? this.locationSubtitle,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      accuracyMeters: accuracyMeters ?? this.accuracyMeters,
      videoDuration: videoDuration ?? this.videoDuration,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      isFavorite: isFavorite ?? this.isFavorite,
      isExternalReference: isExternalReference ?? this.isExternalReference,
      retryCallback:
          clearRetryCallback ? null : (retryCallback ?? this.retryCallback),
    );
  }
}

/// Manages session-scoped recent captures, reference pinning, ghost re-align
/// overlay state, and in-panel before/after comparison for Fulook Fold V2.
///
/// Privacy & reliability guarantees (Spec F.1, F.3, F.4):
/// - Starts EMPTY by default (never auto-loads the user's entire device gallery).
/// - Keeps pinned reference locked by stable [SessionMediaItem.id] (never list index).
/// - Tracks Pending -> Saved -> Failed transitions and retry hooks without
///   dropping prior captures.
/// - Immediately disables pin & ghost if the referenced file is deleted.
class SessionReviewStore extends ChangeNotifier {
  SessionReviewStore({
    String? sessionId,
  }) : sessionId = sessionId ?? 'sess_${DateTime.now().microsecondsSinceEpoch}';

  static const double defaultGhostOpacity = 0.32;
  static const double minGhostOpacity = 0.10;
  static const double maxGhostOpacity = 0.60;
  static const int maxRetainedSessionItems = 60;

  final String sessionId;
  final List<SessionMediaItem> _items = <SessionMediaItem>[];

  int _idSeq = 0;
  String? _selectedId;
  String? _pinnedId;
  bool _followNewest = true;
  int _unseenWhilePinnedCount = 0;
  FoldSidePanelTab _activeTab = FoldSidePanelTab.recent;

  bool _ghostEnabled = false;
  double _ghostOpacity = defaultGhostOpacity;
  bool _ghostTemporarilyHidden = false;

  bool _inPanelCompareActive = false;
  double _inPanelCompareSplit = 0.50;

  String? _lastReferenceNotice;

  List<SessionMediaItem> get items => List<SessionMediaItem>.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;
  int get itemCount => _items.length;

  String? get selectedId => _selectedId;
  String? get pinnedId => _pinnedId;
  bool get followNewest => _followNewest;
  int get unseenWhilePinnedCount => _unseenWhilePinnedCount;
  FoldSidePanelTab get activeTab => _activeTab;

  bool get ghostEnabled => _ghostEnabled && pinnedItem != null;
  double get ghostOpacity => _ghostOpacity;
  bool get ghostTemporarilyHidden => _ghostTemporarilyHidden;
  bool get shouldRenderGhostImage => ghostEnabled && !_ghostTemporarilyHidden;

  bool get inPanelCompareActive => _inPanelCompareActive && canCompareInPanel;
  double get inPanelCompareSplit => _inPanelCompareSplit;
  String? get lastReferenceNotice => _lastReferenceNotice;

  SessionMediaItem? itemById(String? id) {
    if (id == null) return null;
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  SessionMediaItem? get newestItem => _items.isEmpty ? null : _items.first;

  SessionMediaItem? get selectedItem =>
      itemById(_selectedId) ?? newestItem;

  SessionMediaItem? get pinnedItem => itemById(_pinnedId);

  /// The reference photo used for Ghost overlay (strictly the pinned item).
  SessionMediaItem? get ghostReferenceItem => pinnedItem;

  /// The second photo paired with [compareBeforeItem] for in-panel comparison.
  SessionMediaItem? get compareBeforeItem {
    final pinned = pinnedItem;
    if (pinned != null && !pinned.isVideo) return pinned;
    final sel = selectedItem;
    if (sel != null && !sel.isVideo && sel.id != newestPhotoItem?.id) {
      return sel;
    }
    final photos = _items.where((e) => !e.isVideo).toList(growable: false);
    if (photos.length >= 2) return photos[1];
    return null;
  }

  SessionMediaItem? get newestPhotoItem {
    for (final item in _items) {
      if (!item.isVideo) return item;
    }
    return null;
  }

  SessionMediaItem? get compareAfterItem {
    final before = compareBeforeItem;
    final after = newestPhotoItem;
    if (before == null || after == null || before.id == after.id) return null;
    return after;
  }

  bool get canCompareInPanel =>
      compareBeforeItem != null && compareAfterItem != null;

  String _nextId() {
    _idSeq += 1;
    return '${sessionId}_m$_idSeq';
  }

  void clearReferenceNotice() {
    if (_lastReferenceNotice == null) return;
    _lastReferenceNotice = null;
    notifyListeners();
  }

  void setActiveTab(FoldSidePanelTab tab) {
    if (_activeTab == tab) return;
    _activeTab = tab;
    notifyListeners();
  }

  /// Registers a newly captured item immediately in `Pending` (or `Saved`) state.
  ///
  /// When an item is pinned (or user is inspecting an older shot), the view
  /// stays locked on the pinned/selected item and increments
  /// [unseenWhilePinnedCount] (`+N ảnh mới`) instead of hijacking the review pane.
  SessionMediaItem beginCapture({
    required DateTime capturedAt,
    String? tempFilePath,
    Uint8List? previewBytes,
    bool isVideo = false,
    bool isDemo = false,
    SessionMediaStatus initialStatus = SessionMediaStatus.pending,
    String? locationTitle,
    String? locationSubtitle,
    double? latitude,
    double? longitude,
    double? accuracyMeters,
    Duration? videoDuration,
  }) {
    final item = SessionMediaItem(
      id: _nextId(),
      filePath: tempFilePath,
      previewBytes: previewBytes,
      isVideo: isVideo,
      isDemo: isDemo,
      status: initialStatus,
      capturedAt: capturedAt,
      locationTitle: locationTitle,
      locationSubtitle: locationSubtitle,
      latitude: latitude,
      longitude: longitude,
      accuracyMeters: accuracyMeters,
      videoDuration: videoDuration,
    );
    _items.insert(0, item);
    _trimExcessItems();

    if (_pinnedId != null || !_followNewest) {
      _unseenWhilePinnedCount += 1;
      _selectedId ??= item.id;
    } else {
      _selectedId = item.id;
      _unseenWhilePinnedCount = 0;
    }
    notifyListeners();
    return item;
  }

  /// Marks an existing pending capture as saved, updating its final media path
  /// while keeping its stable [id], capture timestamp, and location intact.
  void markSaved(
    String id, {
    required String finalFilePath,
    Uint8List? previewBytes,
    Duration? videoDuration,
  }) {
    final idx = _items.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    _items[idx] = _items[idx].copyWith(
      filePath: finalFilePath,
      previewBytes: previewBytes ?? _items[idx].previewBytes,
      videoDuration: videoDuration ?? _items[idx].videoDuration,
      status: SessionMediaStatus.saved,
      clearErrorMessage: true,
      clearRetryCallback: true,
    );
    notifyListeners();
  }

  /// Marks a capture as failed without deleting the item or losing prior items.
  void markFailed(
    String id, {
    required String errorMessage,
    Future<bool> Function()? retryCallback,
  }) {
    final idx = _items.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    _items[idx] = _items[idx].copyWith(
      status: SessionMediaStatus.failed,
      errorMessage: errorMessage,
      retryCallback: retryCallback,
    );
    notifyListeners();
  }

  /// Re-runs the failed item's retry hook if present.
  Future<bool> retryFailedItem(String id) async {
    final idx = _items.indexWhere((e) => e.id == id);
    if (idx < 0) return false;
    final item = _items[idx];
    final cb = item.retryCallback;
    if (!item.isFailed || cb == null) return false;
    _items[idx] = item.copyWith(
      status: SessionMediaStatus.pending,
      clearErrorMessage: true,
    );
    notifyListeners();
    try {
      final ok = await cb();
      if (!ok) {
        final curIdx = _items.indexWhere((e) => e.id == id);
        if (curIdx >= 0 && _items[curIdx].isPending) {
          _items[curIdx] = _items[curIdx].copyWith(
            status: SessionMediaStatus.failed,
            errorMessage: item.errorMessage ?? 'Save failed',
            retryCallback: cb,
          );
          notifyListeners();
        }
      }
      return ok;
    } catch (e) {
      final curIdx = _items.indexWhere((e) => e.id == id);
      if (curIdx >= 0) {
        _items[curIdx] = _items[curIdx].copyWith(
          status: SessionMediaStatus.failed,
          errorMessage: e.toString(),
          retryCallback: cb,
        );
        notifyListeners();
      }
      return false;
    }
  }

  void selectItem(String id) {
    final target = itemById(id);
    if (target == null) return;
    _selectedId = target.id;
    final isNewest = _items.isNotEmpty && _items.first.id == target.id;
    if (isNewest && _pinnedId == null) {
      _followNewest = true;
      _unseenWhilePinnedCount = 0;
    } else if (!isNewest) {
      _followNewest = false;
    }
    if (_inPanelCompareActive && !canCompareInPanel) {
      _inPanelCompareActive = false;
    }
    notifyListeners();
  }

  /// Jumps directly to the newest captured item and clears `+N ảnh mới`.
  void jumpToNewest() {
    if (_items.isEmpty) return;
    _selectedId = _items.first.id;
    _unseenWhilePinnedCount = 0;
    if (_pinnedId == null) {
      _followNewest = true;
    }
    notifyListeners();
  }

  /// Pins or unpins [targetId] (defaults to currently selected item).
  /// Pinning locks the reference by stable ID across new captures & rotations.
  void togglePin([String? targetId]) {
    final candidate = itemById(targetId ?? _selectedId) ?? selectedItem;
    if (candidate == null || !candidate.canPin) return;
    if (_pinnedId == candidate.id) {
      _pinnedId = null;
      _ghostEnabled = false;
      _ghostTemporarilyHidden = false;
      _inPanelCompareActive = false;
      _followNewest = _items.isNotEmpty && _selectedId == _items.first.id;
      if (_followNewest) _unseenWhilePinnedCount = 0;
    } else {
      _pinnedId = candidate.id;
      _selectedId = candidate.id;
      _followNewest = false;
    }
    notifyListeners();
  }

  void unpin() {
    if (_pinnedId == null && !_ghostEnabled) return;
    _pinnedId = null;
    _ghostEnabled = false;
    _ghostTemporarilyHidden = false;
    _inPanelCompareActive = false;
    _followNewest = _items.isNotEmpty && _selectedId == _items.first.id;
    if (_followNewest) _unseenWhilePinnedCount = 0;
    notifyListeners();
  }

  /// Toggles Ghost re-alignment overlay. Automatically pins the selected photo
  /// when turning Ghost ON if nothing is pinned yet (Spec F.3).
  void toggleGhost([String? targetId]) {
    if (_ghostEnabled && _pinnedId != null) {
      _ghostEnabled = false;
      _ghostTemporarilyHidden = false;
      notifyListeners();
      return;
    }
    final candidate = itemById(targetId ?? _pinnedId ?? _selectedId) ?? selectedItem;
    if (candidate == null || !candidate.canPin) return;
    _pinnedId = candidate.id;
    _selectedId = candidate.id;
    _followNewest = false;
    _ghostEnabled = true;
    _ghostTemporarilyHidden = false;
    notifyListeners();
  }

  void setGhostOpacity(double opacity) {
    final clamped = opacity.clamp(minGhostOpacity, maxGhostOpacity);
    if ((_ghostOpacity - clamped).abs() < 0.001) return;
    _ghostOpacity = clamped;
    notifyListeners();
  }

  void resetGhostOpacity() {
    _ghostOpacity = defaultGhostOpacity;
    _ghostTemporarilyHidden = false;
    notifyListeners();
  }

  void toggleGhostTemporaryVisibility() {
    if (!ghostEnabled) return;
    _ghostTemporarilyHidden = !_ghostTemporarilyHidden;
    notifyListeners();
  }

  void exitGhost() {
    if (!_ghostEnabled && !_ghostTemporarilyHidden) return;
    _ghostEnabled = false;
    _ghostTemporarilyHidden = false;
    notifyListeners();
  }

  void toggleInPanelCompare() {
    if (!canCompareInPanel) {
      _inPanelCompareActive = false;
      notifyListeners();
      return;
    }
    _inPanelCompareActive = !_inPanelCompareActive;
    notifyListeners();
  }

  void setInPanelCompareSplit(double fraction) {
    final clamped = fraction.clamp(0.05, 0.95);
    if ((_inPanelCompareSplit - clamped).abs() < 0.001) return;
    _inPanelCompareSplit = clamped;
    notifyListeners();
  }

  void toggleFavorite(String id) {
    final idx = _items.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    _items[idx] = _items[idx].copyWith(isFavorite: !_items[idx].isFavorite);
    notifyListeners();
  }

  /// Attaches an older photo explicitly chosen by the user via system picker
  /// (never auto-loaded) and pins it as reference.
  SessionMediaItem attachUserPickedReference({
    required String filePath,
    String? locationTitle,
    String? locationSubtitle,
    DateTime? capturedAt,
    bool enableGhost = false,
  }) {
    final existing = _items.where((e) => e.filePath == filePath).firstOrNull;
    if (existing != null) {
      _pinnedId = existing.id;
      _selectedId = existing.id;
      _followNewest = false;
      if (enableGhost) {
        _ghostEnabled = true;
        _ghostTemporarilyHidden = false;
      }
      notifyListeners();
      return existing;
    }
    final item = SessionMediaItem(
      id: _nextId(),
      filePath: filePath,
      status: SessionMediaStatus.saved,
      capturedAt: capturedAt ?? DateTime.now(),
      locationTitle: locationTitle,
      locationSubtitle: locationSubtitle,
      isExternalReference: true,
    );
    _items.add(item);
    _pinnedId = item.id;
    _selectedId = item.id;
    _followNewest = false;
    if (enableGhost) {
      _ghostEnabled = true;
      _ghostTemporarilyHidden = false;
    }
    notifyListeners();
    return item;
  }

  /// Removes a deleted item. If it was pinned or active for ghost overlay,
  /// immediately disables ghost & pin and sets a clear user notice.
  void removeById(String id, {String? missingNotice}) {
    final idx = _items.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    final wasPinned = _pinnedId == id;
    final wasGhost = wasPinned && _ghostEnabled;
    _items.removeAt(idx);

    if (wasPinned) {
      _pinnedId = null;
      _ghostEnabled = false;
      _ghostTemporarilyHidden = false;
      _inPanelCompareActive = false;
      if (wasGhost || missingNotice != null) {
        _lastReferenceNotice =
            missingNotice ?? 'reference_deleted';
      }
    }
    if (_selectedId == id) {
      _selectedId = _items.isNotEmpty ? _items.first.id : null;
      if (_pinnedId == null) {
        _followNewest = true;
        _unseenWhilePinnedCount = 0;
      }
    }
    if (_inPanelCompareActive && !canCompareInPanel) {
      _inPanelCompareActive = false;
    }
    notifyListeners();
  }

  void removeByPath(String filePath, {String? missingNotice}) {
    final match = _items.where((e) => e.filePath == filePath).firstOrNull;
    if (match != null) {
      removeById(match.id, missingNotice: missingNotice);
    }
  }

  /// Verifies stored file paths still exist on disk (e.g. after returning from
  /// Gallery or after process restoration) so deleted files never leave a
  /// stale ghost/pin reference.
  Future<void> verifyPersistedFiles({
    Future<bool> Function(String path)? fileExistsChecker,
  }) async {
    final checker =
        fileExistsChecker ?? ((String p) => File(p).exists());
    final missingIds = <String>[];
    for (final item in List<SessionMediaItem>.from(_items)) {
      if (item.isDemo || item.isPending || item.filePath == null) continue;
      final path = item.filePath!;
      if (path.isEmpty) continue;
      bool exists = false;
      try {
        exists = await checker(path);
      } catch (_) {
        exists = false;
      }
      if (!exists) {
        missingIds.add(item.id);
      }
    }
    for (final id in missingIds) {
      removeById(id, missingNotice: 'reference_deleted');
    }
  }

  /// Drops non-pinned oldest items if session grows very large, ALWAYS keeping
  /// the pinned reference and currently selected item intact.
  void _trimExcessItems() {
    while (_items.length > maxRetainedSessionItems) {
      int removeIdx = _items.length - 1;
      while (removeIdx >= 0 &&
          (_items[removeIdx].id == _pinnedId ||
              _items[removeIdx].id == _selectedId ||
              _items[removeIdx].isPending)) {
        removeIdx -= 1;
      }
      if (removeIdx < 0) break;
      _items.removeAt(removeIdx);
    }
  }
}
