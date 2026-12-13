import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liveplayer/data/remote/lp_api.dart';

void main() {
  Future<ApiErrorKind?> downloadFails(int status) async {
    final api = HttpLpApi(
      baseUrl: 'http://server',
      apiKey: 'key',
      client: MockClient((_) async => http.Response('', status)),
    );
    final dir = await Directory.systemTemp.createTemp('lp_api');
    addTearDown(() => dir.delete(recursive: true));
    try {
      await api.downloadAudio('aaaaaaaaaaa', File('${dir.path}/a.part'));
      return null;
    } on ApiException catch (e) {
      return e.kind;
    }
  }

  test('YouTube refusing the server is told apart from a video that is gone', () async {
    expect(await downloadFails(429), ApiErrorKind.rateLimited);
    expect(await downloadFails(404), ApiErrorKind.notFound);
    expect(await downloadFails(502), ApiErrorKind.server);
  });
}
