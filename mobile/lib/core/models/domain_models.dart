import '../l10n.dart';
import '../utils/action_labels.dart';
import '../utils/action_titles.dart';
import 'event_item.dart';

DateTime _parseDateTime(dynamic value) {
  if (value is DateTime) {
    return value;
  }
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  return parsed ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

DateTime _dayOf(DateTime value) => DateTime(value.year, value.month, value.day);

/// The calendar date at the start of an ISO 8601 text, whatever its offset.
DateTime? _parseWrittenDate(dynamic value) {
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})',
  ).firstMatch(value?.toString() ?? '');
  if (match == null) {
    return null;
  }
  return DateTime(
    int.parse(match[1]!),
    int.parse(match[2]!),
    int.parse(match[3]!),
  );
}

DateTime? _parseNullableDateTime(dynamic value) {
  if (value == null) {
    return null;
  }
  if (value is DateTime) {
    return value;
  }
  final raw = value.toString().trim();
  if (raw.isEmpty) {
    return null;
  }
  return DateTime.tryParse(raw);
}

Map<String, dynamic> _asStringMap(dynamic value) {
  if (value is Map<String, dynamic>) {
    return Map<String, dynamic>.from(value);
  }
  if (value is Map) {
    return value.map((key, val) => MapEntry(key.toString(), val));
  }
  return <String, dynamic>{};
}

int _asInt(dynamic value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double _asDouble(dynamic value) {
  if (value is double) {
    return value;
  }
  if (value is num) {
    return value.toDouble();
  }
  return double.tryParse(value?.toString() ?? '') ?? 0.0;
}

class TaskItem {
  const TaskItem({
    required this.id,
    required this.title,
    required this.description,
    required this.status,
    required this.priority,
    required this.dueAt,
    required this.projectTag,
    required this.parentTaskId,
    required this.createdAt,
    required this.updatedAt,
    this.kind = 'task',
    this.givenOn,
    this.completedAt,
    this.stepOrder,
  });

  factory TaskItem.fromJson(Map<String, dynamic> json) {
    return TaskItem(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      description: json['description']?.toString(),
      status: (json['status'] ?? 'todo').toString(),
      priority: (json['priority'] ?? 'medium').toString(),
      dueAt: _parseNullableDateTime(json['due_at']),
      projectTag: json['project_tag']?.toString(),
      parentTaskId: json['parent_task_id']?.toString(),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
      kind: (json['kind'] ?? 'task').toString(),
      givenOn: DateTime.tryParse('${json['given_on']}'),
      completedAt: _parseNullableDateTime(json['completed_at']),
      stepOrder: int.tryParse('${json['step_order']}'),
    );
  }

  final String id;
  final String title;
  final String? description;
  final String status;
  final String priority;
  final DateTime? dueAt;
  final String? projectTag;
  final String? parentTaskId;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// `task` for work with a deadline, `todo` for a small thing, `someday` for
  /// one without a day.
  final String kind;

  /// The local date on which the task was given.
  final DateTime? givenOn;
  final DateTime? completedAt;

  /// The place among the steps of the main task, when it was given one.
  final int? stepOrder;

  /// Steps with a place come first, then those with the nearest deadline.
  static int compareSteps(TaskItem a, TaskItem b) {
    int order(Comparable<Object>? first, Comparable<Object>? second) =>
        first == null || second == null
        ? (first == null ? 1 : 0) - (second == null ? 1 : 0)
        : first.compareTo(second);
    return [
      order(a.stepOrder, b.stepOrder),
      order(a.dueAt, b.dueAt),
      a.createdAt.compareTo(b.createdAt),
    ].firstWhere((result) => result != 0, orElse: () => 0);
  }

  bool get isDone => status == 'done';

  bool get isOverdue =>
      !isDone &&
      dueAt != null &&
      dueAt!.toUtc().isBefore(DateTime.now().toUtc());

  TaskItem copyWith({
    String? id,
    String? title,
    String? description,
    String? status,
    String? priority,
    DateTime? dueAt,
    String? projectTag,
    String? parentTaskId,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? kind,
    DateTime? completedAt,
  }) {
    return TaskItem(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      status: status ?? this.status,
      priority: priority ?? this.priority,
      dueAt: dueAt ?? this.dueAt,
      projectTag: projectTag ?? this.projectTag,
      parentTaskId: parentTaskId ?? this.parentTaskId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      kind: kind ?? this.kind,
      givenOn: givenOn,
      completedAt: completedAt ?? this.completedAt,
      stepOrder: stepOrder,
    );
  }
}

class ReminderItem {
  const ReminderItem({
    required this.id,
    required this.taskId,
    this.noteId,
    this.debtId,
    this.recurringId,
    this.eventId,
    required this.title,
    required this.remindAt,
    required this.status,
    required this.recurrenceRule,
    required this.createdAt,
    required this.updatedAt,
    this.nextOccurrences = const <DateTime>[],
  });

  factory ReminderItem.fromJson(Map<String, dynamic> json) {
    final rawNext = json['next_occurrences'];
    return ReminderItem(
      id: (json['id'] ?? '').toString(),
      taskId: json['task_id']?.toString(),
      noteId: json['note_id']?.toString(),
      debtId: json['debt_id']?.toString(),
      recurringId: json['recurring_id']?.toString(),
      eventId: json['event_id']?.toString(),
      title: (json['title'] ?? '').toString(),
      remindAt: _parseDateTime(json['remind_at']),
      status: (json['status'] ?? 'scheduled').toString(),
      recurrenceRule: json['recurrence_rule']?.toString(),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
      nextOccurrences: rawNext is List
          ? rawNext.map(_parseDateTime).toList(growable: false)
          : const <DateTime>[],
    );
  }

  final String id;
  final String? taskId;
  final String? noteId;
  final String? debtId;

  /// The subscription whose next date it tells.
  final String? recurringId;

  /// The activity that it tells.
  final String? eventId;
  final String title;
  final DateTime remindAt;
  final String status;
  final String? recurrenceRule;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Coming times as the server computed them; empty when it sends none.
  final List<DateTime> nextOccurrences;

  /// Frequency (`daily`, `weekly`, `monthly`) and interval of a recurrence rule
  /// the server supports; null for no rule or one the server does not repeat.
  static ({String frequency, int interval})? parseRepeat(String? rule) {
    final text = (rule ?? '').trim().toUpperCase().replaceFirst(
      RegExp('^RRULE:'),
      '',
    );
    final parts = <String, String>{};
    for (final part in text.split(';')) {
      final pair = part.split('=');
      if (pair.length != 2 ||
          !const <String>['FREQ', 'INTERVAL', 'BYMONTHDAY'].contains(pair[0])) {
        return null;
      }
      parts[pair[0]] = pair[1];
    }
    final frequency = parts['FREQ']?.toLowerCase();
    if (!const <String>['daily', 'weekly', 'monthly'].contains(frequency)) {
      return null;
    }
    final interval = int.tryParse(parts['INTERVAL'] ?? '1');
    if (interval == null || interval < 1 || interval > 366) {
      return null;
    }
    return (frequency: frequency!, interval: interval);
  }

  bool get isRepeating => parseRepeat(recurrenceRule) != null;

  /// The times that are still after [now], soonest first.
  List<DateTime> upcomingTimes(DateTime now) {
    final times = nextOccurrences.isEmpty
        ? <DateTime>[remindAt]
        : nextOccurrences;
    return <DateTime>[
      for (final time in times)
        if (time.toUtc().isAfter(now.toUtc())) time.toUtc(),
    ];
  }

  /// The time to show: the next one to come, or [remindAt] when none is left.
  DateTime get nextTime {
    final upcoming = upcomingTimes(DateTime.now());
    return upcoming.isEmpty ? remindAt : upcoming.first;
  }

  /// An occurrence of a repeating reminder has passed and is still open.
  bool get isMissed =>
      status == 'scheduled' &&
      isRepeating &&
      !remindAt.toUtc().isAfter(DateTime.now().toUtc());
}

enum CreatedKind { task, reminder }

/// The task or reminder an executed action created.
class CreatedItem {
  const CreatedItem._(this.kind, this.id, this.title);

  /// Null for every other action, and when the result names no object.
  static CreatedItem? fromResult(
    String actionType,
    Map<String, dynamic>? result,
  ) {
    final kind = switch (actionType) {
      'create_task' => CreatedKind.task,
      'create_reminder' => CreatedKind.reminder,
      _ => null,
    };
    if (kind == null || result == null) {
      return null;
    }
    final id = result['${kind.name}_id']?.toString() ?? '';
    if (id.isEmpty) {
      return null;
    }
    final title = _asStringMap(result[kind.name])['title']?.toString().trim();
    return CreatedItem._(kind, id, title ?? '');
  }

  static String addedTitle(CreatedKind kind, String title) =>
      kind == CreatedKind.task
      ? tr('Added task "$title"', 'Menambah tugas "$title"')
      : tr('Added reminder "$title"', 'Menambah pengingat "$title"');

  /// A copy of [result] in which the created object has [title].
  static Map<String, dynamic>? renameResult(
    String actionType,
    Map<String, dynamic>? result,
    String title,
  ) {
    final created = fromResult(actionType, result);
    if (created == null) {
      return result;
    }
    final key = created.kind.name;
    return <String, dynamic>{
      ...result!,
      key: <String, dynamic>{..._asStringMap(result[key]), 'title': title},
    };
  }

  final CreatedKind kind;
  final String id;
  final String title;

  /// Null when the result carries no title.
  String? get displayTitle => title.isEmpty ? null : addedTitle(kind, title);
}

/// What an action does to what, as the title of its card.
String actionTitle(String actionType, Map<String, dynamic> payload) {
  final own = featureActionTitle(actionType, payload);
  if (own != null) {
    return own;
  }
  final note = payload['note_title']?.toString().trim() ?? '';
  if (note.isNotEmpty) {
    return actionType == 'delete_note'
        ? tr('Delete note "$note"', 'Hapus catatan "$note"')
        : tr('Change note "$note"', 'Ubah catatan "$note"');
  }

  final deck = payload['deck']?.toString().trim() ?? '';
  final cards = payload['cards'];
  if (actionType == 'add_cards' && deck.isNotEmpty) {
    final count = cards is List ? cards.length : 0;
    return tr(
      count == 1 ? '1 card for “$deck”' : '$count cards for “$deck”',
      '$count kartu untuk “$deck”',
    );
  }
  final course = payload['course']?.toString().trim() ?? '';
  if (actionType == 'set_grade' && course.isNotEmpty) {
    final letter = payload['letter'];
    return tr('Grade $letter for $course', 'Nilai $letter untuk $course');
  }
  if (actionType == 'start_focus' && course.isNotEmpty) {
    return tr('Focus on $course', 'Fokus $course');
  }
  final projectTitle = payload['project_title']?.toString().trim();
  if (projectTitle != null && projectTitle.isNotEmpty) {
    return projectTitle;
  }

  final title = payload['title']?.toString().trim();
  if (title != null && title.isNotEmpty) {
    if (actionType == 'delete_task') {
      return tr('Delete task "$title"', 'Hapus tugas "$title"');
    }
    if (actionType == 'delete_reminder') {
      return tr('Delete reminder "$title"', 'Hapus pengingat "$title"');
    }
    if (actionType == 'create_reminder') {
      return CreatedItem.addedTitle(CreatedKind.reminder, title);
    }
    if (actionType == 'create_task') {
      return CreatedItem.addedTitle(CreatedKind.task, title);
    }
    return title;
  }

  final summary = payload['summary']?.toString().trim();
  if (summary != null && summary.isNotEmpty) {
    if (actionType == 'create_calendar_event') {
      return tr('Schedule "$summary"', 'Jadwalkan "$summary"');
    }
    if (actionType == 'update_calendar_event') {
      return tr('Update event "$summary"', 'Ubah acara "$summary"');
    }
    if (actionType == 'delete_calendar_event') {
      return tr('Delete event "$summary"', 'Hapus acara "$summary"');
    }
    return summary;
  }

  final content = payload['content']?.toString().trim();
  if (content != null && content.isNotEmpty) {
    return content;
  }

  final description = payload['description']?.toString().trim();
  if (description != null && description.isNotEmpty) {
    if (actionType == 'record_transaction') {
      return description;
    }
    return description;
  }

  final name = payload['name']?.toString().trim();
  if (name != null && name.isNotEmpty) {
    if (actionType == 'update_savings_goal') {
      return tr('Update goal "$name"', 'Ubah target "$name"');
    }
    return name;
  }

  final category = payload['category']?.toString().trim();
  if (category != null && category.isNotEmpty && actionType == 'set_budget') {
    final wallet = payload['wallet_name'];
    final name = wallet == null ? category : '$category · $wallet';
    return tr('Set budget "$name"', 'Atur anggaran "$name"');
  }

  return actionName(actionType);
}

class ActionProposalItem {
  const ActionProposalItem({
    required this.id,
    required this.conversationId,
    required this.actionType,
    required this.riskLevel,
    required this.payload,
    required this.status,
    required this.result,
    required this.canUndo,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ActionProposalItem.fromJson(Map<String, dynamic> json) {
    final rawResult = json['result'];
    return ActionProposalItem(
      id: (json['id'] ?? '').toString(),
      conversationId: json['conversation_id']?.toString(),
      actionType: (json['action_type'] ?? '').toString(),
      riskLevel: (json['risk_level'] ?? '3').toString(),
      payload: _asStringMap(json['payload']),
      status: (json['status'] ?? 'pending').toString(),
      result: rawResult is Map ? _asStringMap(rawResult) : null,
      canUndo: json['can_undo'] == true,
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String id;
  final String? conversationId;
  final String actionType;
  final String riskLevel;
  final Map<String, dynamic> payload;
  final String status;
  final Map<String, dynamic>? result;
  final bool canUndo;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isDestructive => actionType.startsWith('delete_');

  CreatedItem? get createdItem => CreatedItem.fromResult(actionType, result);

  String get displayTitle => actionTitle(actionType, payload);

  String? get displayReason {
    final reason = payload['reason']?.toString().trim();
    if (reason == null || reason.isEmpty) {
      return null;
    }
    return reason;
  }

  ActionProposalItem copyWith({
    String? id,
    String? conversationId,
    String? actionType,
    String? riskLevel,
    Map<String, dynamic>? payload,
    String? status,
    Map<String, dynamic>? result,
    bool? canUndo,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ActionProposalItem(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      actionType: actionType ?? this.actionType,
      riskLevel: riskLevel ?? this.riskLevel,
      payload: payload ?? this.payload,
      status: status ?? this.status,
      result: result ?? this.result,
      canUndo: canUndo ?? this.canUndo,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class ConversationSummary {
  const ConversationSummary({
    required this.id,
    required this.title,
    required this.lastMessageAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ConversationSummary.fromJson(Map<String, dynamic> json) {
    final rawTitle = json['title']?.toString().trim();
    return ConversationSummary(
      id: (json['id'] ?? '').toString(),
      title: (rawTitle != null && rawTitle.isNotEmpty)
          ? rawTitle
          : 'New Conversation',
      lastMessageAt: _parseNullableDateTime(json['last_message_at']),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String id;
  final String title;
  final DateTime? lastMessageAt;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class ToolStatusBadge {
  const ToolStatusBadge({
    required this.tool,
    required this.state,
    required this.summary,
  });

  final String tool;
  final String state;
  final String summary;

  ToolStatusBadge copyWith({String? tool, String? state, String? summary}) {
    return ToolStatusBadge(
      tool: tool ?? this.tool,
      state: state ?? this.state,
      summary: summary ?? this.summary,
    );
  }
}

class InlineActionItem {
  const InlineActionItem({
    required this.proposalId,
    required this.actionType,
    required this.summary,
    required this.isApprovalCard,
    required this.riskLevel,
    required this.payload,
    required this.canUndo,
    required this.status,
    this.result,
  });

  /// An action as the server lists it. One that has run shows as a result, with
  /// Undo, and any other as an approval card.
  factory InlineActionItem.fromProposal(ActionProposalItem proposal) {
    final hasRun = proposal.status == 'executed' || proposal.status == 'undone';
    return InlineActionItem(
      proposalId: proposal.id,
      actionType: proposal.actionType,
      summary: proposal.displayTitle,
      isApprovalCard: !hasRun,
      riskLevel: proposal.riskLevel,
      payload: proposal.payload,
      canUndo: proposal.canUndo,
      status: proposal.status,
      result: proposal.result,
    );
  }

  final String proposalId;
  final String actionType;
  final String summary;
  final bool isApprovalCard;
  final String riskLevel;
  final Map<String, dynamic> payload;
  final bool canUndo;
  final String status;
  final Map<String, dynamic>? result;

  CreatedItem? get createdItem => CreatedItem.fromResult(actionType, result);

  InlineActionItem copyWith({
    String? proposalId,
    String? actionType,
    String? summary,
    bool? isApprovalCard,
    String? riskLevel,
    Map<String, dynamic>? payload,
    bool? canUndo,
    String? status,
    Map<String, dynamic>? result,
  }) {
    return InlineActionItem(
      proposalId: proposalId ?? this.proposalId,
      actionType: actionType ?? this.actionType,
      summary: summary ?? this.summary,
      isApprovalCard: isApprovalCard ?? this.isApprovalCard,
      riskLevel: riskLevel ?? this.riskLevel,
      payload: payload ?? this.payload,
      canUndo: canUndo ?? this.canUndo,
      status: status ?? this.status,
      result: result ?? this.result,
    );
  }
}

class ChatMessageItem {
  const ChatMessageItem({
    required this.id,
    required this.conversationId,
    required this.role,
    required this.content,
    required this.metadata,
    required this.createdAt,
    this.isStreaming = false,
    this.toolStatuses = const <ToolStatusBadge>[],
    this.inlineActions = const <InlineActionItem>[],
  });

  factory ChatMessageItem.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['metadata'];
    final rawActions = json['actions'];
    return ChatMessageItem(
      id: (json['id'] ?? '').toString(),
      conversationId: (json['conversation_id'] ?? '').toString(),
      role: (json['role'] ?? 'assistant').toString(),
      content: (json['content'] ?? '').toString(),
      metadata: rawMeta is Map ? _asStringMap(rawMeta) : null,
      createdAt: _parseDateTime(json['created_at']),
      inlineActions: rawActions is List
          ? rawActions
                .whereType<Map<String, dynamic>>()
                .map(ActionProposalItem.fromJson)
                .map(InlineActionItem.fromProposal)
                .toList()
          : const <InlineActionItem>[],
    );
  }

  final String id;
  final String conversationId;
  final String role;
  final String content;
  final Map<String, dynamic>? metadata;
  final DateTime createdAt;
  final bool isStreaming;
  final List<ToolStatusBadge> toolStatuses;
  final List<InlineActionItem> inlineActions;

  bool get hasPhoto => metadata?['photo'] == true;

  /// The photos that the server has of this message.
  List<String> get imageIds => switch (metadata?['images']) {
    final List ids => [for (final id in ids) '$id'],
    _ => const [],
  };

  /// What was written with the photo, or the whole message without one.
  String get words =>
      hasPhoto ? content.replaceFirst(RegExp(r'^\[Foto\]\s*'), '') : content;

  ChatMessageItem copyWith({
    String? id,
    String? conversationId,
    String? role,
    String? content,
    Map<String, dynamic>? metadata,
    DateTime? createdAt,
    bool? isStreaming,
    List<ToolStatusBadge>? toolStatuses,
    List<InlineActionItem>? inlineActions,
  }) {
    return ChatMessageItem(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      role: role ?? this.role,
      content: content ?? this.content,
      metadata: metadata ?? this.metadata,
      createdAt: createdAt ?? this.createdAt,
      isStreaming: isStreaming ?? this.isStreaming,
      toolStatuses: toolStatuses ?? this.toolStatuses,
      inlineActions: inlineActions ?? this.inlineActions,
    );
  }
}

class MemoryItem {
  const MemoryItem({
    required this.id,
    required this.category,
    required this.content,
    required this.tags,
    required this.isActive,
    required this.sourceMessageId,
    required this.createdAt,
    required this.updatedAt,
  });

  factory MemoryItem.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final tags = rawTags is List
        ? rawTags
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .toList()
        : const <String>[];
    return MemoryItem(
      id: (json['id'] ?? '').toString(),
      category: (json['category'] ?? 'profile').toString(),
      content: (json['content'] ?? '').toString(),
      tags: tags,
      isActive: json['is_active'] is bool ? json['is_active'] as bool : true,
      sourceMessageId: json['source_message_id']?.toString(),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String id;
  final String category;
  final String content;
  final List<String> tags;
  final bool isActive;
  final String? sourceMessageId;
  final DateTime createdAt;
  final DateTime updatedAt;

  MemoryItem copyWith({
    String? id,
    String? category,
    String? content,
    List<String>? tags,
    bool? isActive,
    String? sourceMessageId,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return MemoryItem(
      id: id ?? this.id,
      category: category ?? this.category,
      content: content ?? this.content,
      tags: tags ?? this.tags,
      isActive: isActive ?? this.isActive,
      sourceMessageId: sourceMessageId ?? this.sourceMessageId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class LlmSlotConfig {
  const LlmSlotConfig({
    required this.slot,
    required this.provider,
    required this.modelName,
    required this.baseUrl,
    required this.maskedApiKey,
    required this.hasApiKey,
    required this.source,
    required this.isActive,
  });

  factory LlmSlotConfig.fromJson(Map<String, dynamic> json) {
    return LlmSlotConfig(
      slot: (json['slot'] ?? 'smart').toString(),
      provider: (json['provider'] ?? 'unconfigured').toString(),
      modelName: (json['model_name'] ?? '').toString(),
      baseUrl: json['base_url']?.toString(),
      maskedApiKey: (json['masked_api_key'] ?? '').toString(),
      hasApiKey: json['has_api_key'] == true,
      source: (json['source'] ?? 'unconfigured').toString(),
      isActive: json['is_active'] == true,
    );
  }

  factory LlmSlotConfig.unconfigured(String slot) {
    return LlmSlotConfig(
      slot: slot,
      provider: 'unconfigured',
      modelName: tr('Not configured', 'Belum diatur'),
      baseUrl: null,
      maskedApiKey: '',
      hasApiKey: false,
      source: 'unconfigured',
      isActive: false,
    );
  }

  final String slot;
  final String provider;
  final String modelName;
  final String? baseUrl;
  final String maskedApiKey;
  final bool hasApiKey;
  final String source;
  final bool isActive;
}

class LlmSlotTestResult {
  const LlmSlotTestResult({
    required this.ok,
    required this.slot,
    required this.provider,
    required this.modelName,
    required this.source,
    required this.latencyMs,
    required this.message,
    this.reason,
  });

  factory LlmSlotTestResult.fromJson(Map<String, dynamic> json) {
    return LlmSlotTestResult(
      ok: json['ok'] == true,
      slot: (json['slot'] ?? 'smart').toString(),
      provider: (json['provider'] ?? '').toString(),
      modelName: (json['model_name'] ?? '').toString(),
      source: (json['source'] ?? 'unconfigured').toString(),
      latencyMs: _asInt(json['latency_ms']),
      message: (json['message'] ?? '').toString(),
      reason: json['reason']?.toString(),
    );
  }

  final bool ok;
  final String slot;
  final String provider;
  final String modelName;
  final String source;
  final int latencyMs;
  final String message;

  /// The kind of a failure, such as `key` or `quota`.
  final String? reason;
}

class UserPreferences {
  const UserPreferences({
    required this.timezone,
    required this.language,
    required this.autonomyRules,
    required this.quietHours,
    required this.proactivityLevel,
    this.assistantName,
    this.userAddress,
    this.speakingStyle,
    this.look,
    required this.updatedAt,
  });

  factory UserPreferences.fromJson(Map<String, dynamic> json) {
    final rawRules = json['autonomy_rules'];
    final parsedRules = <String, int>{};
    if (rawRules is Map) {
      for (final entry in rawRules.entries) {
        parsedRules[entry.key.toString()] = _asInt(entry.value);
      }
    }
    final rawQuiet = json['quiet_hours'];
    return UserPreferences(
      timezone: (json['timezone'] ?? 'UTC').toString(),
      language: (json['language'] ?? 'en').toString(),
      autonomyRules: parsedRules,
      quietHours: rawQuiet is Map ? _asStringMap(rawQuiet) : null,
      proactivityLevel: (json['proactivity_level'] ?? 'balanced').toString(),
      assistantName: json['assistant_name'] as String?,
      userAddress: json['user_address'] as String?,
      speakingStyle: json['speaking_style'] as String?,
      look: (json['look'] as Map?)?.map(
        (name, value) => MapEntry('$name', '$value'),
      ),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String timezone;
  final String language;
  final Map<String, int> autonomyRules;
  final Map<String, dynamic>? quietHours;
  final String proactivityLevel;

  /// Null while the assistant has its default name.
  final String? assistantName;

  /// How the assistant calls the user.
  final String? userAddress;
  final String? speakingStyle;

  /// Null from a server that does not know it.
  final Map<String, String>? look;
  final DateTime updatedAt;

  UserPreferences copyWith({
    String? timezone,
    String? language,
    Map<String, int>? autonomyRules,
    Map<String, dynamic>? quietHours,
    String? proactivityLevel,
    DateTime? updatedAt,
  }) {
    return UserPreferences(
      timezone: timezone ?? this.timezone,
      language: language ?? this.language,
      autonomyRules: autonomyRules ?? this.autonomyRules,
      quietHours: quietHours ?? this.quietHours,
      proactivityLevel: proactivityLevel ?? this.proactivityLevel,
      assistantName: assistantName,
      userAddress: userAddress,
      speakingStyle: speakingStyle,
      look: look,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class AuditLogEntry {
  const AuditLogEntry({
    required this.id,
    required this.actor,
    required this.actionType,
    required this.targetType,
    required this.targetId,
    required this.status,
    required this.details,
    required this.createdAt,
  });

  factory AuditLogEntry.fromJson(Map<String, dynamic> json) {
    return AuditLogEntry(
      id: (json['id'] ?? '').toString(),
      actor: (json['actor'] ?? 'assistant').toString(),
      actionType: (json['action_type'] ?? '').toString(),
      targetType: (json['target_type'] ?? '').toString(),
      targetId: json['target_id']?.toString(),
      status: (json['status'] ?? '').toString(),
      details: _asStringMap(json['details']),
      createdAt: _parseDateTime(json['created_at']),
    );
  }

  final String id;
  final String actor;
  final String actionType;
  final String targetType;
  final String? targetId;
  final String status;
  final Map<String, dynamic> details;
  final DateTime createdAt;
}

class ProactiveInsightItem {
  const ProactiveInsightItem({
    required this.code,
    required this.severity,
    required this.title,
    required this.message,
    required this.count,
  });

  factory ProactiveInsightItem.fromJson(Map<String, dynamic> json) {
    return ProactiveInsightItem(
      code: (json['code'] ?? '').toString(),
      severity: (json['severity'] ?? 'low').toString(),
      title: (json['title'] ?? '').toString(),
      message: (json['message'] ?? '').toString(),
      count: _asInt(json['count']),
    );
  }

  final String code;
  final String severity;
  final String title;
  final String message;
  final int count;
}

class DailyBriefingItem {
  const DailyBriefingItem({
    required this.id,
    required this.briefingDate,
    required this.timezone,
    required this.language,
    required this.summaryText,
    required this.highlights,
    required this.insights,
    required this.generatedBy,
    required this.cached,
    required this.quietHoursActive,
    required this.proactivityLevel,
    required this.createdAt,
    required this.updatedAt,
  });

  factory DailyBriefingItem.fromJson(Map<String, dynamic> json) {
    final rawHighlights = json['highlights'];
    final highlights = rawHighlights is List
        ? rawHighlights
              .map((item) => item?.toString().trim() ?? '')
              .where((item) => item.isNotEmpty)
              .toList()
        : const <String>[];
    final rawInsights = json['insights'];
    final insights = rawInsights is List
        ? rawInsights
              .whereType<Map>()
              .map((item) => ProactiveInsightItem.fromJson(_asStringMap(item)))
              .toList()
        : const <ProactiveInsightItem>[];

    return DailyBriefingItem(
      id: (json['id'] ?? '').toString(),
      briefingDate: (json['briefing_date'] ?? '').toString(),
      timezone: (json['timezone'] ?? 'UTC').toString(),
      language: (json['language'] ?? 'en').toString(),
      summaryText: (json['summary_text'] ?? '').toString(),
      highlights: highlights,
      insights: insights,
      generatedBy: (json['generated_by'] ?? 'deterministic').toString(),
      cached: json['cached'] == true,
      quietHoursActive: json['quiet_hours_active'] == true,
      proactivityLevel: (json['proactivity_level'] ?? 'balanced').toString(),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String id;
  final String briefingDate;
  final String timezone;
  final String language;
  final String summaryText;
  final List<String> highlights;
  final List<ProactiveInsightItem> insights;
  final String generatedBy;
  final bool cached;
  final bool quietHoursActive;
  final String proactivityLevel;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class IntegrationConnectionItem {
  const IntegrationConnectionItem({
    required this.id,
    required this.provider,
    required this.authType,
    required this.status,
    required this.accountLabel,
    required this.scopes,
    required this.hasRefreshToken,
    required this.expiresAt,
    required this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  factory IntegrationConnectionItem.fromJson(Map<String, dynamic> json) {
    final rawScopes = json['scopes'];
    final scopes = rawScopes is List
        ? rawScopes
              .map((item) => item?.toString().trim() ?? '')
              .where((item) => item.isNotEmpty)
              .toList()
        : const <String>[];
    return IntegrationConnectionItem(
      id: (json['id'] ?? '').toString(),
      provider: (json['provider'] ?? '').toString(),
      authType: (json['auth_type'] ?? '').toString(),
      status: (json['status'] ?? 'disconnected').toString(),
      accountLabel: json['account_label']?.toString(),
      scopes: scopes,
      hasRefreshToken: json['has_refresh_token'] == true,
      expiresAt: _parseNullableDateTime(json['expires_at']),
      lastError: json['last_error']?.toString(),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String id;
  final String provider;
  final String authType;
  final String status;
  final String? accountLabel;
  final List<String> scopes;
  final bool hasRefreshToken;
  final DateTime? expiresAt;
  final String? lastError;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isConnected => status == 'connected';
  bool get needsReauth => status == 'needs_reauth';
}

class IntegrationCatalogItem {
  const IntegrationCatalogItem({
    required this.provider,
    required this.displayName,
    required this.description,
    required this.oauthFamily,
    required this.supportedAuthTypes,
    required this.oauthConfigured,
    this.oauthClientEditable = false,
    required this.connection,
  });

  factory IntegrationCatalogItem.fromJson(Map<String, dynamic> json) {
    final rawAuthTypes = json['supported_auth_types'];
    final supportedAuthTypes = rawAuthTypes is List
        ? rawAuthTypes
              .map((item) => item?.toString().trim() ?? '')
              .where((item) => item.isNotEmpty)
              .toList()
        : const <String>[];
    final rawConn = json['connection'];
    return IntegrationCatalogItem(
      provider: (json['provider'] ?? '').toString(),
      displayName: (json['display_name'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      oauthFamily: (json['oauth_family'] ?? '').toString(),
      supportedAuthTypes: supportedAuthTypes,
      oauthConfigured: json['oauth_configured'] == true,
      oauthClientEditable: json['oauth_client_editable'] == true,
      connection: rawConn is Map
          ? IntegrationConnectionItem.fromJson(_asStringMap(rawConn))
          : null,
    );
  }

  final String provider;
  final String displayName;
  final String description;
  final String oauthFamily;
  final List<String> supportedAuthTypes;
  final bool oauthConfigured;

  /// Whether the user enters the OAuth client in the app.
  final bool oauthClientEditable;
  final IntegrationConnectionItem? connection;

  bool supportsAuthType(String authType) =>
      supportedAuthTypes.contains(authType);

  IntegrationCatalogItem copyWith({
    String? provider,
    String? displayName,
    String? description,
    String? oauthFamily,
    List<String>? supportedAuthTypes,
    bool? oauthConfigured,
    IntegrationConnectionItem? connection,
    bool clearConnection = false,
  }) {
    return IntegrationCatalogItem(
      provider: provider ?? this.provider,
      displayName: displayName ?? this.displayName,
      description: description ?? this.description,
      oauthFamily: oauthFamily ?? this.oauthFamily,
      supportedAuthTypes: supportedAuthTypes ?? this.supportedAuthTypes,
      oauthConfigured: oauthConfigured ?? this.oauthConfigured,
      oauthClientEditable: oauthClientEditable,
      connection: clearConnection ? null : (connection ?? this.connection),
    );
  }
}

class OAuthAuthorizeInfo {
  const OAuthAuthorizeInfo({
    required this.provider,
    required this.authorizationUrl,
    required this.state,
    required this.expiresIn,
  });

  factory OAuthAuthorizeInfo.fromJson(Map<String, dynamic> json) {
    return OAuthAuthorizeInfo(
      provider: (json['provider'] ?? '').toString(),
      authorizationUrl: (json['authorization_url'] ?? '').toString(),
      state: (json['state'] ?? '').toString(),
      expiresIn: _asInt(json['expires_in']),
    );
  }

  final String provider;
  final String authorizationUrl;
  final String state;
  final int expiresIn;
}

class CalendarEventItem {
  const CalendarEventItem({
    required this.id,
    required this.summary,
    required this.description,
    required this.location,
    required this.start,
    required this.end,
    required this.allDay,
    required this.htmlLink,
    required this.source,
    this.startDate,
    this.endDate,
    this.own,
  });

  factory CalendarEventItem.fromJson(Map<String, dynamic> json) {
    final allDay = json['all_day'] == true;
    return CalendarEventItem(
      id: (json['id'] ?? '').toString(),
      summary: (json['summary'] ?? '').toString(),
      description: json['description']?.toString(),
      location: json['location']?.toString(),
      start: _parseDateTime(json['start']),
      end: _parseDateTime(json['end']),
      allDay: allDay,
      htmlLink: json['html_link']?.toString(),
      source: (json['source'] ?? 'google_calendar').toString(),
      startDate: allDay ? _parseWrittenDate(json['start']) : null,
      endDate: allDay ? _parseWrittenDate(json['end']) : null,
      own: json['event'] is Map
          ? EventItem.fromJson(_asStringMap(json['event']))
          : null,
    );
  }

  final String id;
  final String summary;
  final String? description;
  final String? location;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String? htmlLink;
  final String source;

  /// The dates written in the text of an all-day event. The server writes them
  /// as midnight in its own zone, so they are not converted to the device zone.
  final DateTime? startDate;
  final DateTime? endDate;

  /// What JARVIS keeps of it. Null for one that is only in the connected
  /// calendar.
  final EventItem? own;

  /// The first local day of the event.
  DateTime get firstDay =>
      _dayOf(allDay ? startDate ?? start : start.toLocal());

  /// The last local day of the event. An all-day end date and a timed end at
  /// midnight are not included.
  DateTime get lastDay {
    final first = firstDay;
    if (allDay) {
      final end_ = _dayOf(endDate ?? end);
      return end_.isAfter(first)
          ? DateTime(end_.year, end_.month, end_.day - 1)
          : first;
    }
    if (!end.isAfter(start)) {
      return first;
    }
    return _dayOf(end.toLocal().subtract(const Duration(microseconds: 1)));
  }

  /// Whether the event is on the local calendar day of [day].
  bool isOn(DateTime day) {
    final date = _dayOf(day);
    return !date.isBefore(firstDay) && !date.isAfter(lastDay);
  }
}

/// An overlap between two events, as found by the server.
class CalendarConflictItem {
  const CalendarConflictItem({
    required this.eventA,
    required this.eventB,
    required this.overlapStart,
    required this.overlapEnd,
    required this.overlapMinutes,
  });

  factory CalendarConflictItem.fromJson(Map<String, dynamic> json) {
    final eventB = json['event_b'];
    return CalendarConflictItem(
      eventA: CalendarEventItem.fromJson(_asStringMap(json['event_a'])),
      eventB: eventB is Map
          ? CalendarEventItem.fromJson(_asStringMap(eventB))
          : null,
      overlapStart: _parseDateTime(json['overlap_start']),
      overlapEnd: _parseDateTime(json['overlap_end']),
      overlapMinutes: _asInt(json['overlap_minutes']),
    );
  }

  final CalendarEventItem eventA;
  final CalendarEventItem? eventB;
  final DateTime overlapStart;
  final DateTime overlapEnd;
  final int overlapMinutes;
}

class CalendarEventsSnapshot {
  const CalendarEventsSnapshot({
    required this.connected,
    required this.authType,
    required this.items,
    required this.total,
    required this.warning,
    this.warningCode,
  });

  factory CalendarEventsSnapshot.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map((item) => CalendarEventItem.fromJson(_asStringMap(item)))
              .toList()
        : const <CalendarEventItem>[];
    return CalendarEventsSnapshot(
      connected: json['connected'] == true,
      authType: json['auth_type']?.toString(),
      items: items,
      total: _asInt(json['total']),
      warning: json['warning']?.toString(),
      warningCode: json['warning_code']?.toString(),
    );
  }

  final bool connected;
  final String? authType;
  final List<CalendarEventItem> items;
  final int total;
  final String? warning;
  final String? warningCode;

  /// Why events of the connected calendar are missing, or null.
  String? get warningText => warningCode == 'CALENDAR_UPSTREAM_UNAVAILABLE'
      ? tr(
          'The connected calendar cannot be reached now, so its events may be '
              'missing.',
          'Kalender yang terhubung belum bisa dijangkau, jadi acaranya '
              'mungkin belum lengkap.',
        )
      : (warning?.trim().isEmpty ?? true)
      ? null
      : warning!.trim();

  /// This answer with [own] in place of the activities of JARVIS.
  CalendarEventsSnapshot withOwn(List<CalendarEventItem> own) {
    final all = [...items.where((item) => item.own == null), ...own];
    return CalendarEventsSnapshot(
      connected: connected,
      authType: authType,
      items: all,
      total: all.length,
      warning: warning,
      warningCode: warningCode,
    );
  }

  bool get isReadOnly => authType == 'ics_url';
}

class FinanceTransactionItem {
  const FinanceTransactionItem({
    required this.id,
    required this.userId,
    required this.txType,
    required this.amount,
    required this.currency,
    required this.category,
    required this.description,
    required this.occurredAt,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
    this.walletId,
    this.recurringId,
    this.isLoan = false,
  });

  factory FinanceTransactionItem.fromJson(Map<String, dynamic> json) {
    final rawRecurring = json['recurring_id']?.toString();
    return FinanceTransactionItem(
      id: (json['id'] ?? '').toString(),
      userId: (json['user_id'] ?? '').toString(),
      txType: (json['tx_type'] ?? 'expense').toString(),
      amount: _asDouble(json['amount']),
      currency: (json['currency'] ?? 'IDR').toString(),
      category: (json['category'] ?? 'other').toString(),
      description: (json['description'] ?? '').toString(),
      occurredAt: _parseDateTime(json['occurred_at']),
      notes: json['notes']?.toString(),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
      walletId: json['wallet_id']?.toString(),
      recurringId: rawRecurring == null || rawRecurring.isEmpty
          ? null
          : rawRecurring,
      isLoan: json['is_loan'] == true,
    );
  }

  final String id;
  final String userId;
  final String txType;
  final double amount;
  final String currency;
  final String category;
  final String description;
  final DateTime occurredAt;
  final String? notes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? walletId;
  final String? recurringId;

  /// Money that is lent, borrowed or given back: not spending and not income.
  final bool isLoan;
}

class FinanceBudgetStatusItem {
  const FinanceBudgetStatusItem({
    required this.id,
    required this.category,
    this.walletId,
    this.walletName,
    required this.monthlyLimit,
    required this.currency,
    required this.spent,
    required this.remaining,
    required this.percentUsed,
    required this.isOverBudget,
  });

  factory FinanceBudgetStatusItem.fromJson(Map<String, dynamic> json) {
    return FinanceBudgetStatusItem(
      id: (json['id'] ?? '').toString(),
      category: (json['category'] ?? '').toString(),
      walletId: json['wallet_id']?.toString(),
      walletName: json['wallet_name']?.toString(),
      monthlyLimit: _asDouble(json['monthly_limit']),
      currency: (json['currency'] ?? 'IDR').toString(),
      spent: _asDouble(json['spent']),
      remaining: _asDouble(json['remaining']),
      percentUsed: _asDouble(json['percent_used']),
      isOverBudget: json['is_over_budget'] == true,
    );
  }

  final String id;
  final String category;

  /// The only wallet that counts, or null for all wallets.
  final String? walletId;
  final String? walletName;
  final double monthlyLimit;
  final String currency;
  final double spent;
  final double remaining;
  final double percentUsed;
  final bool isOverBudget;

  /// Tells this budget from the others in a list.
  String get rowKey => walletId == null ? category : '${category}_$walletId';

  /// [name] of the category, with the wallet when only one counts.
  String label(String name) => walletId == null ? name : '$name · $walletName';
}

class FinanceGoalItem {
  const FinanceGoalItem({
    required this.id,
    required this.userId,
    required this.name,
    required this.targetAmount,
    required this.currentAmount,
    required this.currency,
    required this.targetDate,
    required this.status,
    required this.progressPercent,
    required this.createdAt,
    required this.updatedAt,
  });

  factory FinanceGoalItem.fromJson(Map<String, dynamic> json) {
    return FinanceGoalItem(
      id: (json['id'] ?? '').toString(),
      userId: (json['user_id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      targetAmount: _asDouble(json['target_amount']),
      currentAmount: _asDouble(json['current_amount']),
      currency: (json['currency'] ?? 'IDR').toString(),
      targetDate: _parseNullableDateTime(json['target_date']),
      status: (json['status'] ?? 'active').toString(),
      progressPercent: _asDouble(json['progress_percent']),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String id;
  final String userId;
  final String name;
  final double targetAmount;
  final double currentAmount;
  final String currency;
  final DateTime? targetDate;
  final String status;
  final double progressPercent;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Whole percent saved, rounded down so an unfinished goal never reads 100%.
  int get percentSaved {
    final target = (targetAmount * 100).round();
    if (target <= 0) {
      return 0;
    }
    final saved = (currentAmount * 100).round();
    return (saved * 100 ~/ target).clamp(0, 100);
  }
}

class CategorySpendingItem {
  const CategorySpendingItem({
    required this.category,
    required this.total,
    required this.count,
    required this.sharePercent,
  });

  factory CategorySpendingItem.fromJson(Map<String, dynamic> json) {
    return CategorySpendingItem(
      category: (json['category'] ?? '').toString(),
      total: _asDouble(json['total']),
      count: _asInt(json['count']),
      sharePercent: _asDouble(json['share_percent']),
    );
  }

  final String category;
  final double total;
  final int count;
  final double sharePercent;
}

class FinanceSummaryItem {
  const FinanceSummaryItem({
    required this.periodStart,
    required this.periodEnd,
    required this.currency,
    required this.totalIncome,
    required this.totalExpense,
    required this.netCashflow,
    required this.byCategory,
    required this.budgets,
    required this.goals,
  });

  factory FinanceSummaryItem.fromJson(Map<String, dynamic> json) {
    final rawByCategory = json['by_category'];
    final byCategory = rawByCategory is List
        ? rawByCategory
              .whereType<Map>()
              .map((item) => CategorySpendingItem.fromJson(_asStringMap(item)))
              .toList()
        : const <CategorySpendingItem>[];
    final rawBudgets = json['budgets'];
    final budgets = rawBudgets is List
        ? rawBudgets
              .whereType<Map>()
              .map(
                (item) => FinanceBudgetStatusItem.fromJson(_asStringMap(item)),
              )
              .toList()
        : const <FinanceBudgetStatusItem>[];
    final rawGoals = json['goals'];
    final goals = rawGoals is List
        ? rawGoals
              .whereType<Map>()
              .map((item) => FinanceGoalItem.fromJson(_asStringMap(item)))
              .toList()
        : const <FinanceGoalItem>[];

    return FinanceSummaryItem(
      periodStart: _parseDateTime(json['period_start']),
      periodEnd: _parseDateTime(json['period_end']),
      currency: (json['currency'] ?? 'IDR').toString(),
      totalIncome: _asDouble(json['total_income']),
      totalExpense: _asDouble(json['total_expense']),
      netCashflow: _asDouble(json['net_cashflow']),
      byCategory: byCategory,
      budgets: budgets,
      goals: goals,
    );
  }

  final DateTime periodStart;
  final DateTime periodEnd;
  final String currency;
  final double totalIncome;
  final double totalExpense;
  final double netCashflow;
  final List<CategorySpendingItem> byCategory;
  final List<FinanceBudgetStatusItem> budgets;
  final List<FinanceGoalItem> goals;
}

class VisionAnalyzeResult {
  const VisionAnalyzeResult({
    required this.mode,
    required this.detectedKind,
    required this.summary,
    required this.extractedText,
    required this.proposals,
    required this.provider,
    required this.modelName,
  });

  factory VisionAnalyzeResult.fromJson(Map<String, dynamic> json) {
    final rawProposals = json['proposals'];
    final proposals = rawProposals is List
        ? rawProposals
              .whereType<Map>()
              .map((item) => ActionProposalItem.fromJson(_asStringMap(item)))
              .toList()
        : const <ActionProposalItem>[];
    return VisionAnalyzeResult(
      mode: (json['mode'] ?? 'auto').toString(),
      detectedKind: (json['detected_kind'] ?? 'general').toString(),
      summary: (json['summary'] ?? '').toString(),
      extractedText: (json['extracted_text'] ?? '').toString(),
      proposals: proposals,
      provider: (json['provider'] ?? '').toString(),
      modelName: (json['model_name'] ?? '').toString(),
    );
  }

  final String mode;
  final String detectedKind;
  final String summary;
  final String extractedText;
  final List<ActionProposalItem> proposals;
  final String provider;
  final String modelName;
}

class RoutineStepItem {
  const RoutineStepItem({required this.stepType, required this.config});

  factory RoutineStepItem.fromJson(Map<String, dynamic> json) {
    return RoutineStepItem(
      stepType: (json['step_type'] ?? '').toString(),
      config: _asStringMap(json['config']),
    );
  }

  final String stepType;
  final Map<String, dynamic> config;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'step_type': stepType,
    'config': config,
  };
}

class RoutineItem {
  const RoutineItem({
    required this.id,
    required this.name,
    required this.slug,
    required this.description,
    required this.triggerType,
    required this.scheduleTime,
    required this.scheduleDays,
    required this.steps,
    required this.isEnabled,
    required this.isPreset,
    required this.lastRunAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory RoutineItem.fromJson(Map<String, dynamic> json) {
    final rawDays = json['schedule_days'];
    final scheduleDays = rawDays is List ? rawDays.map(_asInt).toList() : null;
    final rawSteps = json['steps'];
    final steps = rawSteps is List
        ? rawSteps
              .whereType<Map>()
              .map((item) => RoutineStepItem.fromJson(_asStringMap(item)))
              .toList()
        : const <RoutineStepItem>[];
    return RoutineItem(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      slug: json['slug']?.toString(),
      description: json['description']?.toString(),
      triggerType: (json['trigger_type'] ?? 'manual').toString(),
      scheduleTime: json['schedule_time']?.toString(),
      scheduleDays: scheduleDays,
      steps: steps,
      isEnabled: json['is_enabled'] is bool ? json['is_enabled'] as bool : true,
      isPreset: json['is_preset'] == true,
      lastRunAt: _parseNullableDateTime(json['last_run_at']),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String id;
  final String name;
  final String? slug;
  final String? description;
  final String triggerType;
  final String? scheduleTime;
  final List<int>? scheduleDays;
  final List<RoutineStepItem> steps;
  final bool isEnabled;
  final bool isPreset;
  final DateTime? lastRunAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  RoutineItem copyWith({
    String? id,
    String? name,
    String? slug,
    String? description,
    String? triggerType,
    String? scheduleTime,
    List<int>? scheduleDays,
    List<RoutineStepItem>? steps,
    bool? isEnabled,
    bool? isPreset,
    DateTime? lastRunAt,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return RoutineItem(
      id: id ?? this.id,
      name: name ?? this.name,
      slug: slug ?? this.slug,
      description: description ?? this.description,
      triggerType: triggerType ?? this.triggerType,
      scheduleTime: scheduleTime ?? this.scheduleTime,
      scheduleDays: scheduleDays ?? this.scheduleDays,
      steps: steps ?? this.steps,
      isEnabled: isEnabled ?? this.isEnabled,
      isPreset: isPreset ?? this.isPreset,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class RoutinePresetItem {
  const RoutinePresetItem({
    required this.slug,
    required this.name,
    required this.description,
    required this.triggerType,
    required this.scheduleTime,
    required this.scheduleDays,
    required this.steps,
  });

  factory RoutinePresetItem.fromJson(Map<String, dynamic> json) {
    final rawDays = json['schedule_days'];
    final scheduleDays = rawDays is List ? rawDays.map(_asInt).toList() : null;
    final rawSteps = json['steps'];
    final steps = rawSteps is List
        ? rawSteps
              .whereType<Map>()
              .map((item) => RoutineStepItem.fromJson(_asStringMap(item)))
              .toList()
        : const <RoutineStepItem>[];
    return RoutinePresetItem(
      slug: (json['slug'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      triggerType: (json['trigger_type'] ?? 'schedule').toString(),
      scheduleTime: json['schedule_time']?.toString(),
      scheduleDays: scheduleDays,
      steps: steps,
    );
  }

  final String slug;
  final String name;
  final String description;
  final String triggerType;
  final String? scheduleTime;
  final List<int>? scheduleDays;
  final List<RoutineStepItem> steps;
}

class RoutineRunStepResultItem {
  const RoutineRunStepResultItem({
    required this.stepType,
    required this.status,
    required this.summary,
    required this.data,
  });

  factory RoutineRunStepResultItem.fromJson(Map<String, dynamic> json) {
    return RoutineRunStepResultItem(
      stepType: (json['step_type'] ?? '').toString(),
      status: (json['status'] ?? 'completed').toString(),
      summary: (json['summary'] ?? '').toString(),
      data: _asStringMap(json['data']),
    );
  }

  final String stepType;
  final String status;
  final String summary;
  final Map<String, dynamic> data;
}

/// One page of a routine's run history; [total] counts all of its runs.
class RoutineRunPage {
  const RoutineRunPage({required this.items, required this.total});

  final List<RoutineRunItem> items;
  final int total;
}

class RoutineRunItem {
  const RoutineRunItem({
    required this.id,
    required this.routineId,
    required this.status,
    required this.summaryText,
    required this.stepResults,
    required this.proposalsCreated,
    required this.proposals,
    required this.triggeredBy,
    required this.createdAt,
  });

  factory RoutineRunItem.fromJson(Map<String, dynamic> json) {
    final rawStepResults = json['step_results'];
    final stepResults = rawStepResults is List
        ? rawStepResults
              .whereType<Map>()
              .map(
                (item) => RoutineRunStepResultItem.fromJson(_asStringMap(item)),
              )
              .toList()
        : const <RoutineRunStepResultItem>[];
    final rawProposals = json['proposals'];
    final proposals = rawProposals is List
        ? rawProposals
              .whereType<Map>()
              .map((item) => ActionProposalItem.fromJson(_asStringMap(item)))
              .toList()
        : const <ActionProposalItem>[];
    return RoutineRunItem(
      id: (json['id'] ?? '').toString(),
      routineId: (json['routine_id'] ?? '').toString(),
      status: (json['status'] ?? 'completed').toString(),
      summaryText: (json['summary_text'] ?? '').toString(),
      stepResults: stepResults,
      proposalsCreated: _asInt(json['proposals_created']),
      proposals: proposals,
      triggeredBy: (json['triggered_by'] ?? 'manual').toString(),
      createdAt: _parseDateTime(json['created_at']),
    );
  }

  final String id;
  final String routineId;
  final String status;
  final String summaryText;
  final List<RoutineRunStepResultItem> stepResults;
  final int proposalsCreated;
  final List<ActionProposalItem> proposals;
  final String triggeredBy;
  final DateTime createdAt;
}
