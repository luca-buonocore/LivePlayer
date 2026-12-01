import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/home/recent_plays.dart';

void main() {
  test('newest first, each once, limited', () {
    var list = <RecentPlay>[];
    list = addRecentPlay(list, const RecentPlay.album('id:1'));
    list = addRecentPlay(list, const RecentPlay.playlist(4));
    list = addRecentPlay(list, const RecentPlay.album('id:1'));
    expect(list, const [RecentPlay.album('id:1'), RecentPlay.playlist(4)]);
    for (var i = 0; i < 20; i++) {
      list = addRecentPlay(list, RecentPlay.playlist(i), max: 5);
    }
    expect(list, hasLength(5));
  });

  test('saved and read back', () {
    for (final p in const [
      RecentPlay.album('name:sirio (concertos)|lazza'),
      RecentPlay.playlist(3),
    ]) {
      expect(RecentPlay.decode(p.encode()), p);
    }
    expect(RecentPlay.decode('nonsense'), isNull);
    expect(RecentPlay.decode('playlist|x'), isNull);
  });
}
