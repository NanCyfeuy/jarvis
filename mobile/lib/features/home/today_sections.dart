/// The parts of the start page that can be hidden and moved, in the order the
/// page has them from the start. Notices that need an answer are not among them.
enum TodaySection { schedule, tasks, todos, workout, habits, spending, week }

/// The order of the sections and which of them are hidden.
class TodayArrangement {
  const TodayArrangement({
    this.order = TodaySection.values,
    this.hidden = const <TodaySection>{},
  });

  /// Reads the stored names, separated by commas. Names that only another
  /// version knows are left out, and a section that is not named stands behind
  /// the one that comes before it from the start.
  factory TodayArrangement.read(String? order, String? hidden) {
    final known = TodaySection.values.asNameMap();
    List<TodaySection> read(String? names) => [
      for (final name in (names ?? '').split(',')) ?known[name],
    ];
    final sections = read(order).toSet().toList();
    for (final section in TodaySection.values) {
      if (sections.contains(section)) {
        continue;
      }
      var at = 0;
      for (var before = section.index - 1; before >= 0 && at == 0; before--) {
        at = sections.indexOf(TodaySection.values[before]) + 1;
      }
      sections.insert(at, section);
    }
    return TodayArrangement(order: sections, hidden: read(hidden).toSet());
  }

  final List<TodaySection> order;
  final Set<TodaySection> hidden;
}
