import 'dart:io';

void main() async {
  final staticDir = Directory('build/web');
  if (!await staticDir.exists()) {
    stderr.writeln('build/web directory does not exist');
    exit(1);
  }
  final staticRootCanonical = await staticDir.resolveSymbolicLinks();
  final rootPrefix = staticRootCanonical.endsWith(Platform.pathSeparator)
      ? staticRootCanonical
      : '$staticRootCanonical${Platform.pathSeparator}';

  final server = await HttpServer.bind(InternetAddress.anyIPv4, 8085);
  stdout.writeln('Fulook Web Server ready at http://localhost:8085/');

  await for (HttpRequest request in server) {
    try {
      if (request.method != 'GET' && request.method != 'HEAD') {
        request.response.statusCode = HttpStatus.methodNotAllowed;
        request.response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
        continue;
      }

      request.response.headers.set('X-Content-Type-Options', 'nosniff');

      final rawPath = request.uri.path;
      if (rawPath == '/fulook_app.apk') {
        final apkFile = await _resolveApkFile(staticRootCanonical);
        if (apkFile != null) {
          request.response.headers.contentType =
              ContentType('application', 'vnd.android.package-archive');
          request.response.headers.set(
            'Content-Disposition',
            'attachment; filename="fulook_app.apk"',
          );
          request.response.headers.contentLength = await apkFile.length();
          if (request.method == 'GET') {
            await request.response.addStream(apkFile.openRead());
          }
        } else {
          request.response.statusCode = HttpStatus.notFound;
          request.response.headers.contentType = ContentType.text;
          if (request.method == 'GET') {
            request.response.write('APK not found');
          }
        }
        continue;
      }

      String decodedPath;
      try {
        decodedPath = Uri.decodeComponent(rawPath);
      } catch (_) {
        request.response.statusCode = HttpStatus.badRequest;
        continue;
      }

      if (decodedPath == '/' || decodedPath.isEmpty) {
        decodedPath = '/index.html';
      }

      final normalizedSegments = <String>[];
      var invalidTraversal = false;
      for (final segment in decodedPath.split('/')) {
        if (segment.isEmpty || segment == '.') continue;
        if (segment == '..' || segment.contains('\\') || segment.contains('\u0000')) {
          invalidTraversal = true;
          break;
        }
        normalizedSegments.add(segment);
      }

      if (invalidTraversal) {
        request.response.statusCode = HttpStatus.forbidden;
        continue;
      }

      final relativePath = normalizedSegments.join(Platform.pathSeparator);
      final candidate = File('$rootPrefix$relativePath');

      File? targetFile;
      if (await candidate.exists()) {
        final resolved = await candidate.resolveSymbolicLinks();
        if (!resolved.startsWith(rootPrefix)) {
          request.response.statusCode = HttpStatus.forbidden;
          continue;
        }
        targetFile = File(resolved);
      } else if (!_looksLikeStaticAsset(decodedPath)) {
        // Extensionless SPA route fallback to index.html
        final indexFile = File('${rootPrefix}index.html');
        if (await indexFile.exists()) {
          targetFile = indexFile;
        }
      }

      if (targetFile == null) {
        request.response.statusCode = HttpStatus.notFound;
        request.response.headers.contentType = ContentType.text;
        if (request.method == 'GET') {
          request.response.write('404 Not Found');
        }
        continue;
      }

      _applyContentTypeAndCacheHeaders(request.response, targetFile.path);
      request.response.headers.contentLength = await targetFile.length();
      if (request.method == 'GET') {
        await request.response.addStream(targetFile.openRead());
      }
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
      } catch (_) {
        // Headers already sent while streaming
      }
    } finally {
      try {
        await request.response.close();
      } catch (_) {
        // Ignore socket close errors
      }
    }
  }
}

Future<File?> _resolveApkFile(String staticRootCanonical) async {
  final candidates = [
    File('$staticRootCanonical${Platform.pathSeparator}fulook_app.apk'),
    File('web${Platform.pathSeparator}fulook_app.apk'),
    File(r'c:\Users\mon2k\OneDrive\Desktop\fulook_app.apk'),
  ];
  for (final file in candidates) {
    if (await file.exists()) {
      return file;
    }
  }
  return null;
}

bool _looksLikeStaticAsset(String path) {
  final lastSlash = path.lastIndexOf('/');
  final basename = lastSlash >= 0 ? path.substring(lastSlash + 1) : path;
  if (basename.contains('.')) return true;
  return path.startsWith('/assets/') ||
      path.startsWith('/canvaskit/') ||
      path.startsWith('/icons/');
}

void _applyContentTypeAndCacheHeaders(HttpResponse response, String filePath) {
  final lower = filePath.toLowerCase();
  if (lower.endsWith('.html')) {
    response.headers.contentType = ContentType.html;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
  } else if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
    response.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/javascript; charset=utf-8',
    );
    if (lower.endsWith('flutter_bootstrap.js') ||
        lower.endsWith('flutter_service_worker.js')) {
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    }
  } else if (lower.endsWith('.json') || lower.endsWith('.map')) {
    response.headers.contentType = ContentType.json;
    if (lower.endsWith('manifest.json') || lower.endsWith('version.json')) {
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    }
  } else if (lower.endsWith('.png')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'image/png');
  } else if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'image/jpeg');
  } else if (lower.endsWith('.webp')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'image/webp');
  } else if (lower.endsWith('.svg')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'image/svg+xml');
  } else if (lower.endsWith('.ico')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'image/x-icon');
  } else if (lower.endsWith('.wasm')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'application/wasm');
  } else if (lower.endsWith('.css')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'text/css; charset=utf-8');
  } else if (lower.endsWith('.ttf')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'font/ttf');
  } else if (lower.endsWith('.otf')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'font/otf');
  } else if (lower.endsWith('.woff')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'font/woff');
  } else if (lower.endsWith('.woff2')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'font/woff2');
  } else if (lower.endsWith('.apk')) {
    response.headers.contentType =
        ContentType('application', 'vnd.android.package-archive');
  }
}
