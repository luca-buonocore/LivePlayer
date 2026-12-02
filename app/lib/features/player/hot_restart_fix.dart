import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as libmpv;
import 'package:path/path.dart' as p;

/// Keeps hot restart working with media_kit on Windows (debug builds only).
///
/// After a hot restart the previous run's mpv player is still alive, and its
/// event callback points into Dart code that no longer exists. media_kit
/// stops that player with `quit` as soon as the new run starts, mpv calls
/// the dead callback, and the whole app closes. This detaches the callback
/// first, so the old player can stop quietly. Call it before
/// MediaKit.ensureInitialized().
void detachPlayersOfPreviousRun() {
  if (!kDebugMode || !Platform.isWindows) return;
  try {
    // Where media_kit keeps, across hot restarts, the list of its players
    // (see its NativeReferenceHolder).
    final file = File(
      p.join(Directory.systemTemp.path, 'com.alexmercerind.media_kit.NativeReferenceHolder.$pid'),
    );
    if (!file.existsSync()) return; // first run
    final address = int.tryParse(file.readAsStringSync().trim());
    if (address == null || address == 0) return;
    final players = Pointer<IntPtr>.fromAddress(address);
    final mpv = libmpv.MPV(DynamicLibrary.open('libmpv-2.dll'));
    const bufferSize = 512; // media_kit's kReferenceBufferSize
    var detached = 0;
    for (var i = 0; i < bufferSize; i++) {
      final handle = players[i];
      if (handle == 0) continue;
      mpv.mpv_set_wakeup_callback(Pointer.fromAddress(handle), nullptr, nullptr);
      detached++;
    }
    if (detached > 0) debugPrint('Hot restart: $detached old player(s) detached');
  } catch (e) {
    debugPrint('Hot restart: old players not detached: $e');
  }
}
