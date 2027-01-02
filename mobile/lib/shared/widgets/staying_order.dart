import 'dart:math' as math;

/// The order of lines that can be ticked. A finished line keeps its place
/// until [clear], even if the list behind it moves or drops it.
class StayingOrder {
  List<String> _shown = const [];

  List<String> get shown => _shown;

  void clear() => _shown = const [];

  /// [ids] as they come now, with each line that [stays] where it stood. No
  /// more than [limit] of them.
  List<String> arrange(
    List<String> ids, {
    required bool Function(String id) stays,
    int? limit,
  }) {
    final held = [
      for (final (at, id) in _shown.indexed)
        if (stays(id)) (at: at, id: id),
    ];
    final heldIds = {for (final line in held) line.id};
    final rest = ids.where((id) => !heldIds.contains(id));
    final result =
        (limit == null ? rest : rest.take(math.max(0, limit - held.length)))
            .toList();
    for (final line in held) {
      result.insert(math.min(line.at, result.length), line.id);
    }
    return _shown = result;
  }
}
