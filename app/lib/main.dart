import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:media_kit/media_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/app_paths.dart';
import 'data/db/database.dart';
import 'features/downloads/audio_repair.dart';
import 'features/downloads/download_manager.dart';
import 'features/player/audio_engine.dart';
import 'features/player/audio_handler.dart';
import 'features/player/hot_restart_fix.dart';
import 'features/player/player_controller.dart';
import 'features/queue/queue_persistence.dart';
import 'features/releases/release_notifier.dart';
import 'features/settings/settings.dart';
import 'features/sync/sync_engine.dart';
import 'features/usage/posthog_sink.dart';
import 'features/usage/usage.dart';
import 'features/wrapped/wrapped_music.dart';
import 'providers.dart';
import 'widgets/disk_cached_image.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The audio engine (libmpv), the same on every platform. In debug on
  // Windows, the player of the run before a hot restart is let go first.
  detachPlayersOfPreviousRun();
  MediaKit.ensureInitialized();
  // Phones stay upright: the app is laid out for portrait only.
  if (Platform.isIOS || Platform.isAndroid) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  final paths = await AppPaths.init();
  final database = AppDatabase.open();
  final settingsStore = SettingsStore();
  final settings = await settingsStore.load();

  try {
    // Tells iOS/Android this is a music app (ducking, interruptions, ...).
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  } catch (e) {
    // Not available on every desktop platform: playback still works.
    debugPrint('Audio session not configured: $e');
  }

  DiskCachedImage.directory = await Directory(
    '${paths.root.path}${Platform.pathSeparator}image_cache',
  ).create();
  unawaited(DiskCachedImage.trim());

  final player = MediaKitEngine();
  final handler = LpAudioHandler(player);
  if (Platform.isIOS || Platform.isAndroid) {
    try {
      // Background playback, lock screen, Control Center, notification,
      // headphone and car buttons.
      await AudioService.init(
        builder: () => handler,
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.luca.liveplayer.playback',
          androidNotificationChannelName: 'Riproduzione',
          androidNotificationIcon: 'mipmap/ic_launcher',
          androidStopForegroundOnPause: false,
        ),
      );
    } catch (e) {
      debugPrint('Audio service not started: $e');
    }
  }

  runApp(
    ProviderScope(
      overrides: [
        appPathsProvider.overrideWithValue(paths),
        databaseProvider.overrideWithValue(database),
        settingsStoreProvider.overrideWithValue(settingsStore),
        initialSettingsProvider.overrideWithValue(settings),
        audioPlayerProvider.overrideWithValue(player),
        wrappedEngineProvider.overrideWithValue(MediaKitEngine.new),
        audioHandlerProvider.overrideWithValue(handler),
        syncAutoStartProvider.overrideWithValue(true),
        if (posthogKey.isNotEmpty) usageSinkProvider.overrideWithValue(PostHogSink()),
        releaseNotifierProvider.overrideWith(systemReleaseNotifier),
        syncMirrorStoreProvider.overrideWithValue(
          SyncMirrorStore(File('${paths.root.path}${Platform.pathSeparator}sync.json')),
        ),
        missingAudioProvider.overrideWith(
          (ref) => MissingAudio(api: () => ref.read(apiProvider), paths: paths),
        ),
        downloadQueueStoreProvider.overrideWithValue(
          DownloadQueueStore(File('${paths.root.path}${Platform.pathSeparator}downloads.json')),
        ),
        downloadsResumeOnForegroundProvider.overrideWithValue(true),
        queueStoreProvider.overrideWithValue(
          QueueStore(File('${paths.root.path}${Platform.pathSeparator}queue.json')),
        ),
      ],
      child: const LivePlayerApp(),
    ),
  );
}
