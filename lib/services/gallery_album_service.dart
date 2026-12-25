import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persistent manager for user Favorites (❤️) and user-created Albums in Gallery.
class GalleryAlbumService extends ChangeNotifier {
  GalleryAlbumService._();
  static final GalleryAlbumService instance = GalleryAlbumService._();

  static const String _keyFavorites = 'fulook_gallery_favorites_v1';
  static const String _keyCustomAlbums = 'fulook_gallery_custom_albums_v1';

  final Set<String> _favorites = {};
  final Set<String> _favoriteKeys = {};
  final Map<String, List<String>> _customAlbums = {};
  bool _loaded = false;
  Future<void>? _loadInFlight;
  Future<void> _persistQueue = Future<void>.value();

  Set<String> get favorites => Set.unmodifiable(_favorites);
  Map<String, List<String>> get customAlbums => Map.unmodifiable(_customAlbums);

  /// Normalizes a media path into a container-independent key so iOS app
  /// updates (which rotate `/Containers/Data/Application/<UUID>/`) never break
  /// Favorites or Custom Albums.
  static String canonicalMediaKey(String path) {
    final normalized = path.replaceAll('\\', '/').trim();
    if (normalized.isEmpty) return '';
    const anchors = <String>[
      '/fulook_media/',
      '/Documents/',
      '/DCIM/Fulook/',
      '/Movies/Fulook/',
    ];
    for (final anchor in anchors) {
      final idx = normalized.lastIndexOf(anchor);
      if (idx >= 0) {
        return normalized.substring(idx + 1);
      }
    }
    return normalized;
  }

  void _rebuildFavoriteKeys() {
    _favoriteKeys
      ..clear()
      ..addAll(_favorites.map(canonicalMediaKey));
  }

  bool isFavorite(String path) {
    if (_favorites.contains(path)) return true;
    final key = canonicalMediaKey(path);
    return key.isNotEmpty && _favoriteKeys.contains(key);
  }

  bool albumContainsPath(String albumName, String path) {
    final list = _customAlbums[albumName];
    if (list == null || list.isEmpty) return false;
    final key = canonicalMediaKey(path);
    for (final stored in list) {
      if (stored == path || canonicalMediaKey(stored) == key) return true;
    }
    return false;
  }

  @visibleForTesting
  void resetForTesting() {
    _favorites.clear();
    _favoriteKeys.clear();
    _customAlbums.clear();
    _loaded = false;
    _loadInFlight = null;
  }

  Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loadInFlight ??= _loadImpl();
  }

  Future<void> _loadImpl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      try {
        final favList = prefs.getStringList(_keyFavorites) ?? const [];
        _favorites
          ..clear()
          ..addAll(favList.where((e) => e.trim().isNotEmpty));
        _rebuildFavoriteKeys();
      } catch (e) {
        debugPrint('GalleryAlbumService.load favorites error: $e');
        _favorites.clear();
        _favoriteKeys.clear();
      }

      try {
        final rawAlbums = prefs.getString(_keyCustomAlbums);
        _customAlbums.clear();
        if (rawAlbums != null && rawAlbums.isNotEmpty) {
          final decoded = jsonDecode(rawAlbums);
          if (decoded is Map<String, dynamic>) {
            decoded.forEach((key, value) {
              if (value is List) {
                _customAlbums[key] =
                    value.whereType<String>().where((e) => e.trim().isNotEmpty).toList();
              }
            });
          }
        }
      } catch (e) {
        debugPrint('GalleryAlbumService.load albums error: $e');
        _customAlbums.clear();
      }

      _loaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('GalleryAlbumService.load error: $e');
    } finally {
      _loadInFlight = null;
    }
  }

  Future<void> toggleFavorite(String path) async {
    await load();
    final key = canonicalMediaKey(path);
    if (isFavorite(path)) {
      _favorites.removeWhere((p) => p == path || canonicalMediaKey(p) == key);
    } else if (key.isNotEmpty) {
      _favorites.add(key);
    }
    _rebuildFavoriteKeys();
    notifyListeners();
    await _persistFavorites();
  }

  Future<bool> createAlbum(String rawName) async {
    await load();
    final name = rawName.trim();
    if (name.isEmpty || _customAlbums.containsKey(name)) return false;
    _customAlbums[name] = <String>[];
    notifyListeners();
    await _persistAlbums();
    return true;
  }

  Future<void> deleteAlbum(String name) async {
    await load();
    if (_customAlbums.remove(name) != null) {
      notifyListeners();
      await _persistAlbums();
    }
  }

  Future<void> addPathsToAlbum(String albumName, Iterable<String> paths) async {
    await load();
    final list = _customAlbums.putIfAbsent(albumName, () => <String>[]);
    final existingKeys = list.map(canonicalMediaKey).toSet();
    bool changed = false;
    for (final p in paths) {
      final key = canonicalMediaKey(p);
      if (key.isEmpty) continue;
      if (!existingKeys.contains(key)) {
        list.insert(0, key);
        existingKeys.add(key);
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
      await _persistAlbums();
    }
  }

  Future<void> removePathsFromAlbum(
    String albumName,
    Iterable<String> paths,
  ) async {
    await load();
    final list = _customAlbums[albumName];
    if (list == null || list.isEmpty) return;
    final removeKeys = paths.map(canonicalMediaKey).toSet();
    final before = list.length;
    list.removeWhere(
      (p) => removeKeys.contains(canonicalMediaKey(p)),
    );
    if (list.length != before) {
      notifyListeners();
      await _persistAlbums();
    }
  }

  Future<void> removePathEverywhere(String path) async {
    await load();
    final key = canonicalMediaKey(path);
    final favBefore = _favorites.length;
    _favorites.removeWhere((p) => p == path || canonicalMediaKey(p) == key);
    final favChanged = _favorites.length != favBefore;
    if (favChanged) _rebuildFavoriteKeys();

    bool albumChanged = false;
    for (final list in _customAlbums.values) {
      final before = list.length;
      list.removeWhere((p) => p == path || canonicalMediaKey(p) == key);
      if (list.length != before) albumChanged = true;
    }
    if (favChanged || albumChanged) {
      notifyListeners();
      if (favChanged) await _persistFavorites();
      if (albumChanged) await _persistAlbums();
    }
  }

  Future<void> _enqueuePersist(Future<void> Function() task) {
    final next = _persistQueue.then((_) => task(), onError: (_) => task());
    _persistQueue = next.catchError((_) {});
    return next;
  }

  Future<void> _persistFavorites() {
    final snapshot = _favorites.toList();
    return _enqueuePersist(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(_keyFavorites, snapshot);
      } catch (e) {
        debugPrint('GalleryAlbumService._persistFavorites error: $e');
      }
    });
  }

  Future<void> _persistAlbums() {
    final encoded = jsonEncode(_customAlbums);
    return _enqueuePersist(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_keyCustomAlbums, encoded);
      } catch (e) {
        debugPrint('GalleryAlbumService._persistAlbums error: $e');
      }
    });
  }
}
