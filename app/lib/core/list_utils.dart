/// Returns a copy of [list] with the element at [from] moved so that it ends
/// up at index [to] of the resulting list.
List<T> moveItem<T>(List<T> list, int from, int to) {
  RangeError.checkValidIndex(from, list, 'from');
  RangeError.checkValidIndex(to, list, 'to');
  final result = List<T>.of(list);
  final item = result.removeAt(from);
  result.insert(to, item);
  return result;
}
