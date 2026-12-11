import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/features/update/update_installer.dart';
import 'package:tourist_safety/features/update/update_models.dart';
import 'package:tourist_safety/features/update/update_service.dart';

String _offerJson({int latest = 25, bool required = false, bool available = true}) => jsonEncode({
      'update_available': available,
      'required': required,
      'min_build': 0,
      'latest_build': latest,
      'latest_name': '2.1.0',
      'notes': ['Faster chat'],
      'size': 9,
      'sha256': 'ab' * 32,
      'url': '/app/download/tok',
    });

void main() {
  late DateTime clock;
  late List<Uri> asked;
  late http.Response Function() answer;

  UpdateService service({int build = 20}) => UpdateService(
        baseUrl: 'https://api.example.test',
        currentBuild: () async => build,
        now: () => clock,
        client: MockClient((r) async {
          asked.add(r.url);
          return answer();
        }),
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clock = DateTime(2026, 12, 11, 10);
    asked = [];
    answer = () => http.Response(_offerJson(), 200);
  });

  group('the version check', () {
    test('asks the server with this build and returns the offer', () async {
      final offer = await service().checkIfDue();
      expect(asked.single.toString(), 'https://api.example.test/app/version?platform=android&build=20');
      expect(offer?.build, 25);
      expect(offer?.name, '2.1.0');
      expect(offer?.notes, ['Faster chat']);
      expect(service().downloadUri(offer!).toString(), 'https://api.example.test/app/download/tok');
    });

    test('does not ask again within 6 hours unless forced', () async {
      final s = service();
      await s.checkIfDue();
      clock = clock.add(const Duration(hours: 5));
      expect(await s.checkIfDue(), isNull);
      expect(asked, hasLength(1));
      expect((await s.checkIfDue(force: true))?.build, 25);
      clock = clock.add(const Duration(hours: 7));
      expect(await s.checkIfDue(), isNotNull);
    });

    test('Later hides that build for 24 hours, a newer build shows at once, a required one always shows', () async {
      final s = service();
      await s.postpone((await s.checkIfDue())!);
      clock = clock.add(const Duration(hours: 7));
      expect(await s.checkIfDue(), isNull); // asked again, hidden by Later
      clock = clock.add(const Duration(hours: 18));
      expect((await s.checkIfDue())?.build, 25); // 25 h after Later
      await s.postpone((await s.checkIfDue(force: true))!);
      answer = () => http.Response(_offerJson(latest: 26), 200);
      expect((await s.checkIfDue(force: true))?.build, 26);
      answer = () => http.Response(_offerJson(required: true), 200);
      expect((await s.checkIfDue(force: true))?.required, isTrue);
    });

    test('no network or a server error is silent and is not remembered as a check', () async {
      final s = UpdateService(
        baseUrl: 'https://api.example.test',
        currentBuild: () async => 20,
        now: () => clock,
        client: MockClient((_) async => throw const SocketException('offline')),
      );
      expect(await s.checkIfDue(), isNull);
      answer = () => http.Response('oops', 500);
      expect(await service().checkIfDue(), isNull);
      answer = () => http.Response(_offerJson(), 200);
      expect(await service().checkIfDue(), isNotNull); // still due: the failures were not recorded
    });

    test('nothing to offer returns null', () async {
      answer = () => http.Response(_offerJson(available: false), 200);
      expect(await service().checkIfDue(), isNull);
    });
  });

  group('the download', () {
    late Directory dir;
    final apk = utf8.encode('0123456789abcdef'); // 16 bytes
    UpdateOffer offer({String? sha}) => UpdateOffer(
        build: 25, name: '2.1.0', notes: const [], required: false, size: apk.length,
        sha256: sha ?? sha256.convert(apk).toString(), url: '/app/download/tok');

    setUp(() => dir = Directory.systemTemp.createTempSync('upd'));
    tearDown(() => dir.deleteSync(recursive: true));

    UpdateInstaller installer(Future<DownloadResponse> Function(Uri, int) open) =>
        UpdateInstaller(dir: dir, open: open);

    test('downloads, reports progress up to 1 and keeps only the verified file', () async {
      final seen = <double>[];
      final file = await installer((u, from) async => DownloadResponse(
            status: 200, body: Stream.fromIterable([apk.sublist(0, 6), apk.sublist(6)]),
          )).download(offer(), Uri.parse('https://x/a'), seen.add);
      expect(file.readAsBytesSync(), apk);
      expect(seen.last, 1.0);
      expect(dir.listSync().map((e) => e.path.split(Platform.pathSeparator).last), ['update-25.apk']);
    });

    test('resumes a partial file when the server answers 206', () async {
      File('${dir.path}/update-25.apk.part').writeAsBytesSync(apk.sublist(0, 6));
      int? askedFrom;
      final file = await installer((u, from) async {
        askedFrom = from;
        return DownloadResponse(status: 206, body: Stream.value(apk.sublist(6)));
      }).download(offer(), Uri.parse('https://x/a'), (_) {});
      expect(askedFrom, 6);
      expect(file.readAsBytesSync(), apk);
    });

    test('starts over when the server ignores the range and sends everything with 200', () async {
      File('${dir.path}/update-25.apk.part').writeAsBytesSync(apk.sublist(0, 6));
      final file = await installer((u, from) async => DownloadResponse(status: 200, body: Stream.value(apk)))
          .download(offer(), Uri.parse('https://x/a'), (_) {});
      expect(file.readAsBytesSync(), apk);
    });

    test('a file with the wrong hash is deleted and never offered to the installer', () async {
      final bad = installer((u, from) async => DownloadResponse(status: 200, body: Stream.value(apk)));
      await expectLater(
        bad.download(offer(sha: '00' * 32), Uri.parse('https://x/a'), (_) {}),
        throwsA(isA<UpdateCorrupt>()),
      );
      expect(dir.listSync(), isEmpty);
    });

    test('a server error is reported, not written to disk', () async {
      final failing = installer((u, from) async => DownloadResponse(status: 404, body: const Stream.empty()));
      await expectLater(failing.download(offer(), Uri.parse('https://x/a'), (_) {}), throwsA(isA<UpdateFailed>()));
      expect(dir.listSync(), isEmpty);
    });
  });

  group('what is new cards', () {
    UpdateOffer withNotes(List<String> notes) => UpdateOffer(
        build: 25, name: '2.1.0', notes: notes, required: false, size: 1, sha256: 'a', url: '/x');

    test('a note is "title :: detail :: icon"; the detail and icon are optional', () {
      final h = withNotes(['Group SOS :: Everyone in your group is alerted at once :: sos', 'Faster chat', ' :: ']).highlights;
      expect(h, hasLength(2));
      expect((h[0].title, h[0].detail, h[0].icon), ('Group SOS', 'Everyone in your group is alerted at once', 'sos'));
      expect((h[1].title, h[1].detail), ('Faster chat', ''));
    });

    test('without an icon one is chosen from the words, with a general one as the last resort', () {
      final h = withNotes(['Faster chat delivery', 'New SOS button', 'Offline maps', 'Bluetooth mesh relay', 'Smaller things']).highlights;
      expect(h.map((n) => n.icon).toList(), ['chat', 'sos', 'map', 'bluetooth', 'star']);
    });

    test('an unknown icon name falls back to the words, then the general icon', () {
      expect(withNotes(['Chat tweaks :: x :: nonsense']).highlights.single.icon, 'chat');
      expect(withNotes(['Misc :: x :: nonsense']).highlights.single.icon, 'star');
    });
  });
}
