/// The photos that a long press on the unselected photo [index] adds: from the nearest selected one to it, both
/// included (`SEL-3`). If one before and one after are equally far, the one before counts.
(int, int) rangeToNearest(int index, {required int length, required bool Function(int index) isSelected}) {
  for (var distance = 1; distance <= index || index + distance < length; distance++) {
    if (index - distance >= 0 && isSelected(index - distance)) return (index - distance, index);
    if (index + distance < length && isSelected(index + distance)) return (index, index + distance);
  }
  return (index, index);
}
