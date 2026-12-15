import 'package:flutter/foundation.dart';
import 'package:posthog_flutter/posthog_flutter.dart';

import 'usage.dart';

/// Given at build time (--dart-define=POSTHOG_KEY=phc_...), never in the
/// repository. Without it the app has no statistics at all.
const posthogKey = String.fromEnvironment('POSTHOG_KEY');

/// The statistics on PostHog, on its servers in Europe. Nothing starts until
/// the user says yes; everything the SDK would collect by itself is off.
class PostHogSink implements UsageSink {
  bool _started = false;
  Future<void> _last = Future.value();

  @override
  void setEnabled(bool on) => _then(() async {
    if (on) {
      if (!_started) {
        await Posthog().setup(_config());
        _started = true;
      }
      await Posthog().optIn();
    } else if (_started) {
      await Posthog().reset(); // a yes after a no starts with another id
      await Posthog().optOut();
    }
  });

  @override
  void capture(String event, Map<String, Object> properties) =>
      _then(() => Posthog().capture(eventName: event, properties: properties));

  static PostHogConfig _config() => PostHogConfig(posthogKey)
    ..host = 'https://eu.i.posthog.com'
    ..personProfiles = PostHogPersonProfiles.never
    ..disableGeoIp = true
    ..captureApplicationLifecycleEvents = false
    ..sessionReplay = false
    ..surveys = false
    ..preloadFeatureFlags = false
    ..sendFeatureFlagEvent = false
    ..capturePushNotificationSubscriptions = false
    ..capturePushNotificationOpened = false
    ..rageClickConfig.enabled = false;

  /// One call at a time, in order; the statistics never break the app.
  void _then(Future<void> Function() call) => _last = _last
      .then((_) => call())
      .catchError((Object e) => debugPrint('Usage statistics: $e'));
}
