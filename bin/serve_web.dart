import 'dart:io';

void main() async {
  final staticDir = Directory('build/web');
  if (!await staticDir.exists()) {
    stderr.writeln('build/web directory does not exist');
    exit(1);
  }

  final server = await HttpServer.bind(InternetAddress.anyIPv4, 8085);
  stdout.writeln('Fulook Web Server ready at http://localhost:8085/');

  await for (HttpRequest request in server) {
    try {
      var path = request.uri.path;
      if (path == '/fulook_app.apk') {
        final apkFile = File('c:\\Users\\mon2k\\OneDrive\\Desktop\\fulook_app.apk');
        if (await apkFile.exists()) {
          request.response.headers.contentType = ContentType('application', 'vnd.android.package-archive');
          request.response.headers.set('Content-Disposition', 'attachment; filename="fulook_app.apk"');
          await request.response.addStream(apkFile.openRead());
          await request.response.close();
          continue;
        }
      }

      if (path == '/' || path.isEmpty) {
        path = '/index.html';
      }

      final cleanPath = path.replaceAll('..', '');
      final file = File('${staticDir.path}$cleanPath');

      if (await file.exists()) {
        if (cleanPath.endsWith('.html')) {
          request.response.headers.contentType = ContentType.html;
        } else if (cleanPath.endsWith('.js')) {
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/javascript; charset=utf-8');
        } else if (cleanPath.endsWith('.json')) {
          request.response.headers.contentType = ContentType.json;
        } else if (cleanPath.endsWith('.png')) {
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'image/png');
        } else if (cleanPath.endsWith('.wasm')) {
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/wasm');
        } else if (cleanPath.endsWith('.css')) {
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'text/css');
        } else if (cleanPath.endsWith('.ttf')) {
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'font/ttf');
        } else if (cleanPath.endsWith('.otf')) {
          request.response.headers.set(HttpHeaders.contentTypeHeader, 'font/otf');
        }

        await request.response.addStream(file.openRead());
      } else {
        final indexFile = File('${staticDir.path}/index.html');
        request.response.headers.contentType = ContentType.html;
        await request.response.addStream(indexFile.openRead());
      }
    } catch (e) {
      request.response.statusCode = HttpStatus.internalServerError;
    } finally {
      await request.response.close();
    }
  }
}
