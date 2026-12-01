import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/search/search_logic.dart';

void main() {
  test('the same title on another album is another song', () {
    final have = SongIdentities()..add('Cupido', 'Lazza', 'SIRIO');
    expect(have.contains('Cupido', 'Lazza', 'SIRIO'), isTrue);
    expect(have.contains('CUPIDO', 'lazza', 'sirio'), isTrue);
    expect(have.contains('Cupido', 'Lazza', 'SIRIO (Concertos)'), isFalse);
    expect(have.contains('Cupido', 'Lazza', null), isTrue); // a single: same song
    expect(
      (SongIdentities()..add('Cupido', 'Lazza', null)).contains('Cupido', 'Lazza', 'X'),
      isTrue,
    );
  });
}
