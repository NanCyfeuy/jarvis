class NoteItem {
  const NoteItem({
    required this.id,
    required this.title,
    required this.name,
    this.course,
    this.isPinned = false,
    this.color,
    this.isArchived = false,
    this.preview = '',
    this.body = '',
    this.ticksDone = 0,
    this.ticksTotal = 0,
    this.photoIds = const <String>[],
    required this.createdAt,
    required this.updatedAt,
  });

  factory NoteItem.fromJson(Map<String, dynamic> json) {
    int count(String key) => json[key] is int ? json[key] as int : 0;
    DateTime time(String key) =>
        DateTime.tryParse('${json[key]}') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final title = '${json['title'] ?? ''}';
    final photoIds = json['photo_ids'];
    return NoteItem(
      id: '${json['id'] ?? ''}',
      title: title,
      name: '${json['name'] ?? title}',
      course: json['course']?.toString(),
      isPinned: json['is_pinned'] == true,
      color: json['color']?.toString(),
      isArchived: json['is_archived'] == true,
      preview: '${json['preview'] ?? ''}',
      body: '${json['body'] ?? ''}',
      ticksDone: count('ticks_done'),
      ticksTotal: count('ticks_total'),
      photoIds: [
        if (photoIds is List)
          for (final id in photoIds) '$id',
      ],
      createdAt: time('created_at'),
      updatedAt: time('updated_at'),
    );
  }

  final String id;
  final String title;

  /// The title, or else the first line. Empty without both.
  final String name;
  final String? course;
  final bool isPinned;

  /// The name of a hue, or null without a colour.
  final String? color;
  final bool isArchived;

  /// The start of the text, or in a search the text around the hit.
  final String preview;

  /// The whole text. A list leaves it empty.
  final String body;
  final int ticksDone;
  final int ticksTotal;

  /// Oldest first.
  final List<String> photoIds;
  final DateTime createdAt;
  final DateTime updatedAt;
}
