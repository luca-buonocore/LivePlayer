import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/search/search_logic.dart';
import '../features/settings/settings.dart';
import 'disk_cached_image.dart';

/// The avatar of the artist's YouTube channel, by artist name; null when the
/// server does not find it or is not reachable. Kept for the whole session.
final artistPictureProvider = FutureProvider.family<String?, String>((ref, key) async {
  // The last known address is remembered, so the picture (kept on disk by
  // DiskCachedImage) shows up offline too.
  final prefsKey = 'artistPicture.$key';
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {}
  try {
    final url = await ref.watch(apiProvider).artistPicture(key);
    if (url != null) await prefs?.setString(prefsKey, url);
    return url ?? prefs?.getString(prefsKey);
  } catch (_) {
    return prefs?.getString(prefsKey);
  }
});

/// Shows the artist's YouTube avatar, and [fallback] while it loads or when
/// there is none (offline, unknown artist).
class ArtistPicture extends ConsumerWidget {
  const ArtistPicture({super.key, required this.name, required this.fallback, this.size});

  final String name;
  final Widget fallback;
  final double? size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(artistPictureProvider(normalizeForSearch(name))).value;
    if (url == null) return fallback;
    return Image(
      image: DiskCachedImage(url),
      width: size,
      height: size,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (_, child, frame, sync) => frame == null && !sync ? fallback : child,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
