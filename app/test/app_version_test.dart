import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_version.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<String> version(String build) {
    PackageInfo.setMockInitialValues(
      appName: 'LivePlayer',
      packageName: 'x',
      version: '1.2.0',
      buildNumber: build,
      buildSignature: '',
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container.read(appVersionProvider.future);
  }

  test('the version carries the build it was made from', () async {
    expect(await version('53'), '1.2.0 (build 53)');
    expect(await version(''), '1.2.0');
  });
}
