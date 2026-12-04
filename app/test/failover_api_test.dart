import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/remote/failover_api.dart';
import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/data/remote/remote_models.dart';

import 'fake_api.dart';

/// A PC: on or off.
class _Pc extends FakeLpApi {
  _Pc(this.name, {this.on = true});
  final String name;
  bool on;
  int syncs = 0;

  void _check() {
    if (!on) throw const ApiException(ApiErrorKind.unreachable, 'off');
  }

  @override
  Future<void> checkConnection() async => _check();

  @override
  Future<List<RemoteResult>> search(
    String query, {
    int limit = 10,
    bool officialOnly = false,
  }) async {
    _check();
    return [RemoteResult(videoId: name, title: query, channel: name)];
  }

  @override
  Future<Map<String, Object?>> sync(Map<String, Object?> body) async {
    _check();
    syncs++;
    return const {};
  }
}

void main() {
  test('search goes to the first PC that is on', () async {
    final desktop = _Pc('fisso', on: false);
    final laptop = _Pc('portatile');
    final api = FailoverLpApi([desktop, laptop]);

    expect((await api.search('x')).single.videoId, 'portatile');
  });

  test('when the PC in use goes off, the other one takes over', () async {
    final desktop = _Pc('fisso');
    final laptop = _Pc('portatile');
    final api = FailoverLpApi([desktop, laptop]);

    expect((await api.search('x')).single.videoId, 'fisso');
    desktop.on = false;
    expect((await api.search('x')).single.videoId, 'portatile');
  });

  test('every PC off: unreachable', () async {
    final api = FailoverLpApi([_Pc('fisso', on: false), _Pc('portatile', on: false)]);
    await expectLater(
      api.search('x'),
      throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiErrorKind.unreachable)),
    );
  });

  test('the library is synced with the first PC only', () async {
    final desktop = _Pc('fisso');
    final laptop = _Pc('portatile');
    final api = FailoverLpApi([desktop, laptop]);
    await api.sync(const {});
    expect((desktop.syncs, laptop.syncs), (1, 0));

    desktop.on = false;
    await expectLater(api.sync(const {}), throwsA(isA<ApiException>()));
    expect(laptop.syncs, 0);
  });

  test('addresses: any separator, normalized', () {
    expect(serverList(' 100.1.2.3:8787,\n100.4.5.6:8787 ; http://x/ '), [
      'http://100.1.2.3:8787',
      'http://100.4.5.6:8787',
      'http://x',
    ]);
  });
}
