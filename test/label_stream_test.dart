import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:balikobot_dart/balikobot_dart.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  BalikobotClient buildClient(http.Client httpClient) => BalikobotClient(
    Config(user: 'user', apiKey: 'key', httpClient: httpClient),
  );

  http.StreamedResponse labelResponse(
    String contentType,
    Stream<List<int>> body, {
    String? disposition,
  }) => http.StreamedResponse(
    body,
    200,
    headers: {'content-type': contentType, 'content-disposition': ?disposition},
  );

  group('downloadLabelTo', () {
    test('streams the validated body and returns its metadata', () async {
      final pdf = utf8.encode('%PDF-1.4 streamed label');
      var requests = 0;
      final client = buildClient(
        MockClient.streaming((request, body) async {
          requests++;
          expect(request.method, 'GET');
          expect(
            request.url.toString(),
            'https://pdf.balikobot.cz/labels/2026/label.pdf',
          );
          expect(request.headers['authorization'], isNull);
          expect(request.headers['accept'], isNull);
          return labelResponse(
            'application/pdf',
            Stream<List<int>>.fromIterable([pdf.sublist(0, 5), pdf.sublist(5)]),
            disposition: 'attachment; filename="label-42.pdf"',
          );
        }),
      );
      addTearDown(client.close);
      final consumer = _ByteConsumer();
      final sink = IOSink(consumer);
      addTearDown(sink.close);

      final download = await client.downloadLabelTo(
        'https://pdf.balikobot.cz/labels/2026/label.pdf',
        sink,
      );

      expect(consumer.bytes, pdf);
      expect(download.filename, 'label-42.pdf');
      expect(download.contentType, 'application/pdf');
      expect(requests, 1);
    });

    test('rejects a bad prefix before writing anything', () async {
      final bodies = <String, List<int>>{
        'wrong magic': utf8.encode('not a pdf'),
        'short prefix': utf8.encode('%PD'),
        'empty body': <int>[],
      };
      for (final entry in bodies.entries) {
        var requests = 0;
        final client = buildClient(
          MockClient.streaming((request, body) async {
            requests++;
            return labelResponse(
              'application/pdf',
              Stream<List<int>>.value(entry.value),
            );
          }),
        );
        addTearDown(client.close);
        final consumer = _ByteConsumer();
        final sink = IOSink(consumer);
        addTearDown(sink.close);

        await expectLater(
          client.downloadLabelTo('https://pdf.balikobot.cz/label.pdf', sink),
          throwsA(
            isA<BalikobotException>().having(
              (error) => error.code,
              'code',
              BalikobotError.invalidResponse,
            ),
          ),
          reason: entry.key,
        );
        expect(consumer.bytes, isEmpty, reason: entry.key);
        expect(requests, 1, reason: entry.key);
      }
    });

    test('rejects a foreign host before the first request', () async {
      var requests = 0;
      final client = buildClient(
        MockClient.streaming((request, body) async {
          requests++;
          return labelResponse(
            'application/pdf',
            Stream<List<int>>.value(utf8.encode('%PDF-1.4 label')),
          );
        }),
      );
      addTearDown(client.close);
      final consumer = _ByteConsumer();
      final sink = IOSink(consumer);
      addTearDown(sink.close);

      await expectLater(
        client.downloadLabelTo('https://hostile.example.test/label.pdf', sink),
        throwsA(
          isA<BalikobotException>().having(
            (error) => error.code,
            'code',
            BalikobotError.invalidRequest,
          ),
        ),
      );
      expect(consumer.bytes, isEmpty);
      expect(requests, 0);
    });

    test('enforces the 4 MiB label limit', () async {
      const limit = 4 << 20;
      const chunkSize = 64 << 10;
      final chunk = Uint8List(chunkSize)..fillRange(0, chunkSize, 0x61);
      final chunks = <List<int>>[
        utf8.encode('%PDF-'),
        for (var index = 0; index < 64; index++) chunk,
      ];
      final client = buildClient(
        MockClient.streaming((request, body) async {
          return labelResponse(
            'application/pdf',
            Stream<List<int>>.fromIterable(chunks),
          );
        }),
      );
      addTearDown(client.close);
      final consumer = _ByteConsumer();
      final sink = IOSink(consumer);
      addTearDown(sink.close);

      await expectLater(
        client.downloadLabelTo('https://pdf.balikobot.cz/label.pdf', sink),
        throwsA(
          isA<BalikobotException>().having(
            (error) => error.code,
            'code',
            BalikobotError.invalidResponse,
          ),
        ),
      );
      expect(consumer.bytes.length, greaterThan(0));
      expect(consumer.bytes.length, lessThanOrEqualTo(limit));
    });

    test('propagates a sink failure unchanged', () async {
      final failure = StateError('sink is closed');
      final client = buildClient(
        MockClient.streaming((request, body) async {
          return labelResponse(
            'application/pdf',
            Stream<List<int>>.value(utf8.encode('%PDF-1.4 label')),
          );
        }),
      );
      addTearDown(client.close);
      final sink = IOSink(_FailingConsumer(failure));

      await expectLater(
        client.downloadLabelTo('https://pdf.balikobot.cz/label.pdf', sink),
        throwsA(same(failure)),
      );
    });

    test('classifies a mid-stream failure as unavailable', () async {
      final controller = StreamController<List<int>>();
      final client = buildClient(
        MockClient.streaming((request, body) async {
          return labelResponse('application/pdf', controller.stream);
        }),
      );
      addTearDown(client.close);
      final consumer = _ByteConsumer();
      final sink = IOSink(consumer);
      addTearDown(sink.close);

      final download = client.downloadLabelTo(
        'https://pdf.balikobot.cz/label.pdf',
        sink,
      );
      controller
        ..add(utf8.encode('%PDF-1.4 partial'))
        ..addError(StateError('connection lost'));
      unawaited(controller.close());

      await expectLater(
        download,
        throwsA(
          isA<BalikobotException>().having(
            (error) => error.code,
            'code',
            BalikobotError.unavailable,
          ),
        ),
      );
      expect(consumer.bytes, isNotEmpty);
    });

    test('classifies a stalled body as unavailable', () async {
      final controller = StreamController<List<int>>();
      final client = buildClient(
        MockClient.streaming((request, body) async {
          return labelResponse('application/pdf', controller.stream);
        }),
      );
      addTearDown(client.close);
      final consumer = _ByteConsumer();
      final sink = IOSink(consumer);
      addTearDown(sink.close);

      await expectLater(
        client.downloadLabelTo(
          'https://pdf.balikobot.cz/label.pdf',
          sink,
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(
          isA<BalikobotException>().having(
            (error) => error.code,
            'code',
            BalikobotError.unavailable,
          ),
        ),
      );
      expect(consumer.bytes, isEmpty);
      await controller.close();
    });

    test('names the file from the URL or the media type', () async {
      final cases =
          <({String url, String contentType, List<int> body, String name})>[
            (
              url: 'https://pdf.balikobot.cz/labels/label.zpl',
              contentType: 'application/zpl',
              body: utf8.encode('^XA^FO50,50^FDLabel^FS^XZ'),
              name: 'label.zpl',
            ),
            (
              url: 'https://pdf.balikobot.cz/labels/',
              contentType: 'application/pdf',
              body: utf8.encode('%PDF-1.4 label'),
              name: 'label.pdf',
            ),
            (
              url: 'https://pdf.balikobot.cz/labels.bin',
              contentType: 'application/pdf',
              body: utf8.encode('%PDF-1.4 label'),
              name: 'passwd',
            ),
          ];
      for (final entry in cases) {
        final client = buildClient(
          MockClient.streaming((request, body) async {
            return labelResponse(
              entry.contentType,
              Stream<List<int>>.value(entry.body),
              disposition: entry.name == 'passwd'
                  ? 'attachment; filename="../../etc/passwd"'
                  : null,
            );
          }),
        );
        addTearDown(client.close);
        final sink = IOSink(_ByteConsumer());
        addTearDown(sink.close);

        final download = await client.downloadLabelTo(entry.url, sink);

        expect(download.filename, entry.name, reason: entry.url);
        expect(download.contentType, entry.contentType, reason: entry.url);
      }
    });
  });

  group('downloadBatchLabelsTo', () {
    test('streams a ZIP archive for several packages', () async {
      final archive = utf8.encode('PK\x03\x04zip archive bytes');
      var requests = 0;
      final client = buildClient(
        MockClient.streaming((request, body) async {
          requests++;
          if (request.method == 'POST') {
            expect(request.url.path, '/ppl/labels');
            final payload =
                jsonDecode(await body.bytesToString()) as Map<String, dynamic>;
            expect(payload['package_ids'], ['add-ppl-1', 'add-ppl-2']);
            return labelResponse(
              'application/json',
              Stream<List<int>>.value(
                utf8.encode(
                  jsonEncode({
                    'status': 200,
                    'labels_url': 'https://pdf.balikobot.cz/labels.bin',
                  }),
                ),
              ),
            );
          }
          expect(request.url.path, '/labels.bin');
          return labelResponse(
            'application/zip',
            Stream<List<int>>.value(archive),
          );
        }),
      );
      addTearDown(client.close);
      final consumer = _ByteConsumer();
      final sink = IOSink(consumer);
      addTearDown(sink.close);

      final download = await client.downloadBatchLabelsTo(Carrier.ppl, const [
        'add-ppl-1',
        'add-ppl-2',
      ], sink);

      expect(consumer.bytes, archive);
      expect(download.filename, 'labels.bin');
      expect(download.contentType, 'application/zip');
      expect(requests, 2);
    });

    test('rejects an invalid package id before the network', () async {
      var requests = 0;
      final client = buildClient(
        MockClient.streaming((request, body) async {
          requests++;
          return labelResponse(
            'application/pdf',
            Stream<List<int>>.value(utf8.encode('%PDF-1.4 label')),
          );
        }),
      );
      addTearDown(client.close);
      final consumer = _ByteConsumer();
      final sink = IOSink(consumer);
      addTearDown(sink.close);

      await expectLater(
        client.downloadBatchLabelsTo(Carrier.ppl, const ['bad\nid'], sink),
        throwsA(
          isA<BalikobotException>().having(
            (error) => error.code,
            'code',
            BalikobotError.invalidRequest,
          ),
        ),
      );
      expect(consumer.bytes, isEmpty);
      expect(requests, 0);
    });

    test('rejects a foreign lookup URL before the body request', () async {
      var requests = 0;
      final client = buildClient(
        MockClient.streaming((request, body) async {
          requests++;
          return labelResponse(
            'application/json',
            Stream<List<int>>.value(
              utf8.encode(
                jsonEncode({
                  'status': 200,
                  'labels_url': 'https://hostile.example.test/labels.pdf',
                }),
              ),
            ),
          );
        }),
      );
      addTearDown(client.close);
      final consumer = _ByteConsumer();
      final sink = IOSink(consumer);
      addTearDown(sink.close);

      await expectLater(
        client.downloadBatchLabelsTo(Carrier.ppl, const ['add-ppl-1'], sink),
        throwsA(
          isA<BalikobotException>().having(
            (error) => error.code,
            'code',
            BalikobotError.invalidResponse,
          ),
        ),
      );
      expect(consumer.bytes, isEmpty);
      expect(requests, 1);
    });
  });
}

class _ByteConsumer implements StreamConsumer<List<int>> {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  Uint8List get bytes => _builder.toBytes();

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _builder.add(chunk);
    }
  }

  @override
  Future<void> close() async {}
}

class _FailingConsumer implements StreamConsumer<List<int>> {
  _FailingConsumer(this.failure);

  final Object failure;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final _ in stream) {
      throw failure;
    }
  }

  @override
  Future<void> close() async {}
}
