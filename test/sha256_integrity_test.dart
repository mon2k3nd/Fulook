import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fulook/services/offline_pdf_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel pathChannel =
      MethodChannel('plugins.flutter.io/path_provider');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StorageService.instance.clearMemoryCacheForTest();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    StorageService.instance.clearMemoryCacheForTest();
  });

  group('FIPS 180-4 SHA-256 & RFC 4231 HMAC-SHA256 vectors', () {
    test('matches official NIST FIPS 180-4 SHA-256 vectors', () {
      expect(
        StorageService.computeBytesSha256(Uint8List(0)),
        'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855',
      );
      expect(
        StorageService.computeBytesSha256(
          Uint8List.fromList(utf8.encode('abc')),
        ),
        'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD',
      );
      // Multi-block 56-byte message requiring extra padding block
      expect(
        StorageService.computeBytesSha256(
          Uint8List.fromList(
            utf8.encode(
              'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
            ),
          ),
        ),
        '248D6A61D20638B8E5C026930C3E6039A33CE45964FF2167F6ECEDD419DB06C1',
      );
    });

    test('streaming SHA-256 matches in-memory SHA-256 across chunk sizes',
        () async {
      final payload = Uint8List.fromList(
        List<int>.generate(4096, (i) => (i * 31 + 7) & 0xFF),
      );
      final expected = StorageService.computeBytesSha256(payload);

      Stream<List<int>> irregularChunks() async* {
        int offset = 0;
        const sizes = [1, 7, 13, 64, 65, 511, 1024];
        int idx = 0;
        while (offset < payload.length) {
          final size = sizes[idx % sizes.length];
          final end = (offset + size).clamp(0, payload.length);
          yield payload.sublist(offset, end);
          offset = end;
          idx++;
        }
      }

      final streamed =
          await StorageService.computeStreamSha256(irregularChunks());
      expect(streamed, expected);

      final tempDir =
          await Directory.systemTemp.createTemp('fulook_stream_sha_');
      try {
        final largePayload = Uint8List.fromList(
          List<int>.generate(350 * 1024, (i) => (i * 17 + 3) & 0xFF),
        );
        final file = File('${tempDir.path}/large.bin');
        await file.writeAsBytes(largePayload, flush: true);

        final fileSha = await StorageService.computeFileSha256(file);
        expect(fileSha, StorageService.computeBytesSha256(largePayload));
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('matches official RFC 4231 HMAC-SHA256 test vectors', () {
      // RFC 4231 Test Case 1
      final key1 = List<int>.filled(20, 0x0B);
      final data1 = utf8.encode('Hi There');
      expect(
        StorageService.computeHmacSha256Hex(key1, data1),
        'B0344C61D8DB38535CA8AFCEAF0BF12B881DC200C9833DA726E9376C2E32CFF7',
      );

      // RFC 4231 Test Case 2
      final key2 = utf8.encode('Jefe');
      final data2 = utf8.encode('what do ya want for nothing?');
      expect(
        StorageService.computeHmacSha256Hex(key2, data2),
        '5BDCC146BF60754E6A042426089575C75A003F089D2739839DEC58B964EC3843',
      );

      // RFC 4231 Test Case 6 (key > 64 bytes)
      final key6 = List<int>.filled(131, 0xAA);
      final data6 = utf8.encode('Test Using Larger Than Block-Size Key - Hash Key First');
      expect(
        StorageService.computeHmacSha256Hex(key6, data6),
        '60E431591EE0B67F0D8A26AACBF5B77F8E0BC6213728C5140546040F0EE37F54',
      );
    });

    test('formatSha256SumLine emits standard sha256sum format', () {
      final line = StorageService.formatSha256SumLine(
        'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD',
        '/storage/emulated/0/Fulook/FUL_20261208.jpg',
      );
      expect(
        line,
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  FUL_20261208.jpg',
      );
    });

    test('compactCodeFromSha256, shortSha256, and verifyCompactCode Crockford Base32 codec', () {
      const abcSha =
          'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD';
      final compact = StorageService.compactCodeFromSha256(abcSha);
      expect(compact, 'Q9W1-DFWF-077Y-MGA1');
      expect(compact, matches(RegExp(r'^[0-9A-HJKMNP-TV-Z]{4}(-[0-9A-HJKMNP-TV-Z]{4}){3}$')));
      expect(compact, isNot(contains(RegExp(r'[ILOU]'))));

      final short = StorageService.shortSha256(abcSha);
      expect(short, 'SHA:Q9W1-DFWF-077Y-MGA1');
      expect(short, isNot(contains('...')));
      expect(short, isNot(contains('…')));
      expect(StorageService.shortSha256(''), '');
      expect(StorageService.compactCodeFromSha256('not-hex'), '');

      // Valid matches: canonical, lowercase, no dashes/spaces, prefixes, Crockford O->0 / I,L->1
      expect(StorageService.verifyCompactCode(compact, abcSha), isTrue);
      expect(StorageService.verifyCompactCode(short, abcSha), isTrue);
      expect(
        StorageService.verifyCompactCode('sha256: q9w1 dfwf o77y mga1', abcSha),
        isTrue,
      );
      expect(
        StorageService.verifyCompactCode('SHA-256:q9w1-dfwf-077y-mgal', abcSha),
        isTrue,
      );
      expect(
        StorageService.verifyCompactCode('SHA:Q9W1DFWF077YMGAI', abcSha),
        isTrue,
      );

      // Tamper / mismatch rejection
      expect(StorageService.verifyCompactCode('SHA:Q9W1-DFWF-077Y-MGA2', abcSha), isFalse);
      expect(StorageService.verifyCompactCode('SHA:Q9W1-DFWF-077Y', abcSha), isFalse);
      expect(StorageService.verifyCompactCode('', abcSha), isFalse);
      expect(
        StorageService.verifyCompactCode(
          short,
          'E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855',
        ),
        isFalse,
      );
    });
  });

  group('Tamper-evident seals, dual-hash, chain, and verification', () {
    test('dual-hash, note edit preservation, and file/metadata tamper detection',
        () async {
      final tempDir =
          await Directory.systemTemp.createTemp('fulook_integrity_test_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathChannel, (MethodCall call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return tempDir.path;
          }
          return null;
        });

        final stampedSrc = File('${tempDir.path}/src_stamped.jpg');
        final rawSrc = File('${tempDir.path}/src_raw.jpg');
        final imgA = img.Image(width: 64, height: 64);
        img.fill(imgA, color: img.ColorRgba8(20, 100, 200, 255));
        final imgB = img.Image(width: 64, height: 64);
        img.fill(imgB, color: img.ColorRgba8(200, 90, 20, 255));
        final stampedBytes = Uint8List.fromList(img.encodeJpg(imgA));
        final rawBytes = Uint8List.fromList(img.encodeJpg(imgB));
        await stampedSrc.writeAsBytes(stampedBytes);
        await rawSrc.writeAsBytes(rawBytes);

        final storage = StorageService.instance;
        final saved = await storage.savePhoto(
          stampedSrc,
          originalRawFile: rawSrc,
          metadata: MediaMetadata(
            timestamp: DateTime(2026, 12, 8, 9, 15, 0),
            latitude: 21.0285,
            longitude: 105.8542,
            address: 'Hoàn Kiếm, Hà Nội',
            projectName: 'DA-SHA256',
            inspectorName: 'KS. Minh',
            burnedIn: true,
          ),
        );

        final loaded = await storage.loadMediaMetadata(saved);
        expect(loaded, isNotNull);
        expect(loaded!.sha256Hash, StorageService.computeBytesSha256(stampedBytes));
        expect(loaded.originalSha256, StorageService.computeBytesSha256(rawBytes));
        expect(loaded.captureSealSha256, isNotNull);
        expect(loaded.metadataSealSha256, isNotNull);
        expect(loaded.deviceHmacSha256, isNotNull);
        expect(loaded.chainIndex, 1);
        expect(loaded.prevChainSha256, 'GENESIS');

        // 1. Clean verification passes all checks.
        final okReport = await storage.verifyMediaIntegrity(saved);
        expect(okReport.status, IntegrityStatus.verified);
        expect(okReport.state, IntegrityState.verified);
        expect(okReport.captureSealValid, isTrue);
        expect(okReport.metadataSealValid, isTrue);
        expect(okReport.hmacValid, isTrue);
        expect(okReport.originalValid, isTrue);

        // 2. Authorized note edit preserves captureSealSha256 while re-sealing metadataSealSha256.
        final noted = await storage.updateMediaNote(saved, 'Đã kiểm tra xong');
        expect(noted, isNotNull);
        expect(noted!.captureSealSha256, loaded.captureSealSha256);
        expect(noted.metadataSealSha256, isNot(equals(loaded.metadataSealSha256)));
        final notedReport = await storage.verifyMediaIntegrity(saved);
        expect(notedReport.status, IntegrityStatus.verified);
        expect(notedReport.captureSealValid, isTrue);
        expect(notedReport.metadataSealValid, isTrue);
        expect(notedReport.hmacValid, isTrue);

        // 3. Proof certificate JSON contains verifiable fields & certificateSha256.
        final proofJson =
            storage.buildProofCertificateJson(saved, noted, notedReport);
        final decodedProof = jsonDecode(proofJson) as Map<String, dynamic>;
        expect(decodedProof['schema'], 'fulook.integrity.proof.v1');
        expect(decodedProof['status'], 'verified');
        expect(decodedProof['sha256'], noted.sha256Hash);
        expect(decodedProof['originalSha256'], noted.originalSha256);
        expect(decodedProof['certificateSha256'], isNotNull);

        // 4. Tampering GPS coordinates in .meta.json triggers metadataTampered.
        final metaFile = File(StorageService.metadataPathFor(saved.path));
        final savedJson = jsonDecode(await metaFile.readAsString())
            as Map<String, dynamic>;
        final tamperedMetaMap = Map<String, dynamic>.from(savedJson)
          ..['latitude'] = 10.7769;
        await metaFile.writeAsString(jsonEncode(tamperedMetaMap), flush: true);
        final metaTamperReport = await storage.verifyMediaIntegrity(saved);
        expect(metaTamperReport.status, IntegrityStatus.metadataTampered);
        expect(metaTamperReport.state, IntegrityState.tampered);
        expect(metaTamperReport.captureSealValid, isFalse);

        // Restore valid .meta.json, then tamper original archive file.
        await metaFile.writeAsString(jsonEncode(savedJson), flush: true);
        final origFile = File(noted.originalPath!);
        final origBackup = await origFile.readAsBytes();
        await origFile.writeAsBytes([9, 8, 7, 6], flush: true);
        final origTamperReport = await storage.verifyMediaIntegrity(saved);
        expect(origTamperReport.status, IntegrityStatus.fileTampered);
        expect(origTamperReport.originalValid, isFalse);

        // Restore original archive, then tamper main photo bytes.
        await origFile.writeAsBytes(origBackup, flush: true);
        await saved.writeAsBytes([1, 2, 3, 4], flush: true);
        final fileTamperReport = await storage.verifyMediaIntegrity(saved);
        expect(fileTamperReport.status, IntegrityStatus.fileTampered);
        expect(fileTamperReport.state, IntegrityState.tampered);

        // 5. Missing file returns missingFile.
        final missingReport = await storage.verifyMediaIntegrity(
          File('${tempDir.path}/does_not_exist.jpg'),
        );
        expect(missingReport.status, IntegrityStatus.missingFile);
        expect(missingReport.state, IntegrityState.unverified);

        // 6. Unsealed file (no .meta.json) returns unsealed.
        final unsealedFile = File('${tempDir.path}/unsealed.jpg');
        await unsealedFile.writeAsBytes(stampedBytes, flush: true);
        final unsealedReport = await storage.verifyMediaIntegrity(unsealedFile);
        expect(unsealedReport.status, IntegrityStatus.unsealed);
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('batch audit verifyAllMediaIntegrity & report manifest SHA-256',
        () async {
      final tempDir =
          await Directory.systemTemp.createTemp('fulook_batch_audit_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathChannel, (MethodCall call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return tempDir.path;
          }
          return null;
        });

        final storage = StorageService.instance;
        final src1 = File('${tempDir.path}/p1.jpg');
        final src2 = File('${tempDir.path}/p2.jpg');
        final imgData = img.Image(width: 40, height: 40);
        img.fill(imgData, color: img.ColorRgba8(50, 120, 90, 255));
        final jpg = Uint8List.fromList(img.encodeJpg(imgData));
        await src1.writeAsBytes(jpg);
        await src2.writeAsBytes(jpg);

        final f1 = await storage.savePhoto(
          src1,
          metadata: MediaMetadata(timestamp: DateTime(2026, 12, 8, 10, 0)),
        );
        final f2 = await storage.savePhoto(
          src2,
          metadata: MediaMetadata(timestamp: DateTime(2026, 12, 8, 10, 1)),
        );
        final m2 = await storage.loadMediaMetadata(f2);
        expect(m2?.chainIndex, 2);

        // Tamper f2 on disk.
        await f2.writeAsBytes([0, 1, 2, 3], flush: true);

        final summary = await storage.verifyAllMediaIntegrity();
        expect(summary.totalChecked, 2);
        expect(summary.verifiedCount, 1);
        expect(summary.fileTamperedCount, 1);
        expect(summary.tamperedCount, 1);
        expect(summary.allVerified, isFalse);
        expect(summary.manifestSha256.length, 64);

        final manifestHash = OfflinePdfService.computeReportManifestSha256(
          projectName: 'Test Project',
          inspectorName: 'KS. A',
          generatedAt: DateTime(2026, 12, 8, 10, 5),
          entries: [
            (
              fileName: f1.path.split(RegExp(r'[/\\]')).last,
              sha256: StorageService.computeBytesSha256(jpg),
              status: 'verified',
            ),
          ],
        );
        expect(manifestHash.length, 64);
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test(
        'watermarkSealCode and rawSha256 persist and verify even when saveOriginal == false',
        () async {
      final tempDir =
          await Directory.systemTemp.createTemp('fulook_wm_seal_no_orig_');
      try {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathChannel, (MethodCall call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return tempDir.path;
          }
          return null;
        });

        final stampedSrc = File('${tempDir.path}/stamped_only.jpg');
        final im = img.Image(width: 48, height: 48);
        img.fill(im, color: img.ColorRgba8(33, 150, 243, 255));
        final stampedBytes = Uint8List.fromList(img.encodeJpg(im));
        await stampedSrc.writeAsBytes(stampedBytes);

        // Simulated pre-watermark raw capture SHA-256 when saveOriginal == false (originalRawFile == null).
        const rawCaptureSha =
            'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD';
        final expectedSealCode = StorageService.shortSha256(rawCaptureSha);

        final storage = StorageService.instance;
        final saved = await storage.savePhoto(
          stampedSrc,
          originalRawFile: null,
          rawSha256: rawCaptureSha,
          watermarkSealCode: expectedSealCode,
          metadata: MediaMetadata(
            timestamp: DateTime(2026, 12, 14, 10, 30, 0),
            latitude: 21.0285,
            longitude: 105.8542,
            burnedIn: true,
          ),
        );

        final loaded = await storage.loadMediaMetadata(saved, bypassCache: true);
        expect(loaded, isNotNull);
        expect(loaded!.originalPath, isNull);
        expect(loaded.originalSha256, rawCaptureSha);
        expect(loaded.rawSha256, rawCaptureSha);
        expect(loaded.watermarkSealCode, expectedSealCode);

        final okReport = await storage.verifyMediaIntegrity(saved);
        expect(okReport.status, IntegrityStatus.verified);
        expect(okReport.watermarkSealValid, isTrue);

        // Compact code verification against raw capture SHA-256 and stamped SHA-256.
        final compactOkRaw =
            await storage.verifyMediaWithCompactCode(saved, expectedSealCode);
        expect(compactOkRaw.status, IntegrityStatus.verified);
        expect(compactOkRaw.watermarkSealValid, isTrue);

        final stampedCompact = StorageService.shortSha256(loaded.sha256Hash!);
        final compactOkStamped =
            await storage.verifyMediaWithCompactCode(saved, stampedCompact);
        expect(compactOkStamped.status, IntegrityStatus.verified);
        expect(compactOkStamped.watermarkSealValid, isTrue);

        final compactMismatch = await storage.verifyMediaWithCompactCode(
          saved,
          'SHA:0000-0000-0000-0000',
        );
        expect(compactMismatch.status, IntegrityStatus.metadataTampered);
        expect(compactMismatch.watermarkSealValid, isFalse);

        // Tampering watermarkSealCode in sidecar triggers metadataTampered.
        final metaFile = File(StorageService.metadataPathFor(saved.path));
        final savedJson =
            jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
        final tamperedMap = Map<String, dynamic>.from(savedJson)
          ..['watermarkSealCode'] = 'SHA:0000-0000-0000-0000';
        await metaFile.writeAsString(jsonEncode(tamperedMap), flush: true);

        final tamperedReport = await storage.verifyMediaIntegrity(saved);
        expect(tamperedReport.status, IntegrityStatus.metadataTampered);
        expect(tamperedReport.watermarkSealValid, isFalse);
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
