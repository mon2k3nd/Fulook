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
  final Map<String, List<String>> _customAlbums = {};
  bool _loaded = false;
  Future<void>? _loadInFlight;
  Future<void> _persistQueue = Future<void>.value();

  Set<String> get favorites => Set.unmodifiable(_favorites);
  Map<String, List<String>> get customAlbums => Map.unmodifiable(_customAlbums);

  bool isFavorite(String path) => _favorites.contains(path);

  Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loadInFlight ??= _loadImpl();
  }

  Future<void> _loadImpl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final favList = prefs.getStringList(_keyFavorites) ?? const [];
      _favorites
        ..clear()
        ..addAll(favList);

      final rawAlbums = prefs.getString(_keyCustomAlbums);
      if (rawAlbums != null && rawAlbums.isNotEmpty) {
        final decoded = jsonDecode(rawAlbums);
        if (decoded is Map<String, dynamic>) {
          _customAlbums.clear();
          decoded.forEach((key, value) {
            if (value is List) {
              _customAlbums[key] = value.whereType<String>().toList();
            }
          });
        }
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
    if (_favorites.contains(path)) {
      _favorites.remove(path);
    } else {
      _favorites.add(path);
    }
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
    bool changed = false;
    for (final p in paths) {
      if (!list.contains(p)) {
        list.insert(0, p);
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
      await _persistAlbums();
    }
  }

  Future<void> removePathEverywhere(String path) async {
    await load();
    bool favChanged = _favorites.remove(path);
    bool albumChanged = false;
    for (final list in _customAlbums.values) {
      if (list.remove(path)) albumChanged = true;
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
