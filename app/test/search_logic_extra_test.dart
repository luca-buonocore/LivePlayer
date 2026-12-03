import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/search/search_logic.dart';

void main() {
  test('track identity is title and artist regardless of album', () {
    final have = SongIdentities()..add('Cupido', 'Lazza', 'SIRIO');
    expect(have.contains('Cupido', 'Lazza', 'SIRIO'), isTrue);
    expect(have.contains('CUPIDO', 'lazza', 'SIRIO (Concertos)'), isTrue);
    expect(have.contains('Cupido', 'Altro', 'SIRIO'), isFalse);
  });
}
