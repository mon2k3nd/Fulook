import 'dart:async';
import 'dart:io';

Future<void> main() async {
  final staticDir = Directory('build/web');
  if (!await staticDir.exists()) {
    stderr.writeln('build/web directory does not exist');
    exit(1);
  }
  final staticRootCanonical = await staticDir.resolveSymbolicLinks();
  final rootPrefix = staticRootCanonical.endsWith(Platform.pathSeparator)
      ? staticRootCanonical
      : '$staticRootCanonical${Platform.pathSeparator}';

  const port = 8085;
  HttpServer server;
  try {
    // Dual-stack (IPv6 any + IPv4-mapped) so both http://localhost (::1 on
    // modern Windows) and http://127.0.0.1 / LAN IPv4 clients connect.
    server = await HttpServer.bind(InternetAddress.anyIPv6, port, v6Only: false);
  } on SocketException {
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } on SocketException catch (e) {
      stderr.writeln(
        'Cannot bind port $port: ${e.osError?.message ?? e.message}. '
        'Is another Fulook server already running?',
      );
      exit(1);
    }
  }
  stdout.writeln('Fulook Web Server ready at http://localhost:8085/');

  final signalSubs = <StreamSubscription<ProcessSignal>>[];
  var shuttingDown = false;
  Future<void> shutdown() async {
    if (shuttingDown) return;
    shuttingDown = true;
    stdout.writeln('Shutting down Fulook Web Server...');
    for (final sub in signalSubs) {
      await sub.cancel();
    }
    await server.close(force: false);
  }

  signalSubs.add(ProcessSignal.sigint.watch().listen((_) => unawaited(shutdown())));
  if (!Platform.isWindows) {
    signalSubs.add(
      ProcessSignal.sigterm.watch().listen((_) => unawaited(shutdown())),
    );
  }

  try {
    await for (final request in server) {
      unawaited(_handleRequest(request, staticRootCanonical, rootPrefix));
    }
  } finally {
    for (final sub in signalSubs) {
      await sub.cancel();
    }
  }
}

Future<void> _handleRequest(
  HttpRequest request,
  String staticRootCanonical,
  String rootPrefix,
) async {
  try {
    if (request.method != 'GET' && request.method != 'HEAD') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      request.response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      return;
    }

    request.response.headers.set('X-Content-Type-Options', 'nosniff');

    final rawPath = request.uri.path;
    if (rawPath == '/fulook_app.apk') {
      final apkFile = await _resolveApkFile(staticRootCanonical);
      if (apkFile != null) {
        request.response.headers.contentType =
            ContentType('application', 'vnd.android.package-archive');
        request.response.headers.set(
          HttpHeaders.cacheControlHeader,
          'no-cache',
        );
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
      return;
    }

    String decodedPath;
    try {
      decodedPath = Uri.decodeComponent(rawPath);
    } catch (_) {
      request.response.statusCode = HttpStatus.badRequest;
      return;
    }

    final normalizedSegments = <String>[];
    var invalidTraversal = false;
    for (final segment in decodedPath.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..' ||
          segment.contains('\\') ||
          segment.contains('\u0000') ||
          segment.contains(':')) {
        invalidTraversal = true;
        break;
      }
      normalizedSegments.add(segment);
    }

    if (invalidTraversal) {
      request.response.statusCode = HttpStatus.forbidden;
      return;
    }

    if (normalizedSegments.isEmpty) {
      normalizedSegments.add('index.html');
    }

    final relativePath = normalizedSegments.join(Platform.pathSeparator);
    final candidate = File('$rootPrefix$relativePath');

    File? targetFile;
    if (await candidate.exists()) {
      final resolved = await candidate.resolveSymbolicLinks();
      final isWithinRoot = Platform.isWindows
          ? resolved.toLowerCase().startsWith(rootPrefix.toLowerCase())
          : resolved.startsWith(rootPrefix);
      if (!isWithinRoot) {
        request.response.statusCode = HttpStatus.forbidden;
        return;
      }
      targetFile = File(resolved);
    } else if (!await Directory('$rootPrefix$relativePath').exists() &&
        !_looksLikeStaticAsset(decodedPath)) {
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
      return;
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
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
  } else if (lower.endsWith('.webmanifest')) {
    response.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/manifest+json; charset=utf-8',
    );
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
  } else if (lower.endsWith('.json') || lower.endsWith('.map')) {
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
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
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
  } else if (lower.endsWith('.css')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'text/css; charset=utf-8');
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
  } else if (lower.endsWith('.ttf')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'font/ttf');
  } else if (lower.endsWith('.otf')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'font/otf');
  } else if (lower.endsWith('.woff')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'font/woff');
  } else if (lower.endsWith('.woff2')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'font/woff2');
  } else if (lower.endsWith('.bin')) {
    response.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
  } else if (lower.endsWith('.apk')) {
    response.headers.contentType =
        ContentType('application', 'vnd.android.package-archive');
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
  }
}
