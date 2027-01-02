/// The parts of the start page that can be hidden and moved, in the order the
/// page has them from the start. Notices that need an answer are not among them.
enum TodaySection { schedule, tasks, todos, workout, habits, spending, week }

/// How the start page is laid out.
enum TodayLayout { list, tiles, line }

/// The layout, the order of the sections and which of them are hidden.
class TodayArrangement {
  const TodayArrangement({
    this.order = TodaySection.values,
    this.hidden = const <TodaySection>{},
    this.layout = TodayLayout.list,
  });

  /// Reads the stored names, separated by commas. Names that only another
  /// version knows are left out, and a section that is not named stands behind
  /// the one that comes before it from the start.
  factory TodayArrangement.read(
    String? order,
    String? hidden, [
    String? layout,
  ]) {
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
    return TodayArrangement(
      order: sections,
      hidden: read(hidden).toSet(),
      layout: TodayLayout.values.asNameMap()[layout] ?? TodayLayout.list,
    );
  }

  final List<TodaySection> order;
  final Set<TodaySection> hidden;
  final TodayLayout layout;

  /// The order of the tiles. Until the user moves a section, the two half tiles
  /// stand together.
  List<TodaySection> get tileOrder =>
      order.indexed.every((item) => item.$2.index == item.$1)
      ? const [
          TodaySection.schedule,
          TodaySection.tasks,
          TodaySection.habits,
          TodaySection.todos,
          TodaySection.spending,
          TodaySection.workout,
          TodaySection.week,
        ]
      : order;
}
