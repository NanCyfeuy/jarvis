DateTime _parseDateTime(dynamic value) {
  if (value is DateTime) {
    return value;
  }
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  return parsed ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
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

  bool get isDone => status == 'done';

  bool get isOverdue =>
      !isDone && dueAt != null && dueAt!.toUtc().isBefore(DateTime.now().toUtc());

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
    );
  }
}

class ReminderItem {
  const ReminderItem({
    required this.id,
    required this.taskId,
    required this.title,
    required this.remindAt,
    required this.status,
    required this.recurrenceRule,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ReminderItem.fromJson(Map<String, dynamic> json) {
    return ReminderItem(
      id: (json['id'] ?? '').toString(),
      taskId: json['task_id']?.toString(),
      title: (json['title'] ?? '').toString(),
      remindAt: _parseDateTime(json['remind_at']),
      status: (json['status'] ?? 'scheduled').toString(),
      recurrenceRule: json['recurrence_rule']?.toString(),
      createdAt: _parseDateTime(json['created_at']),
      updatedAt: _parseDateTime(json['updated_at']),
    );
  }

  final String id;
  final String? taskId;
  final String title;
  final DateTime remindAt;
  final String status;
  final String? recurrenceRule;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class DashboardSummary {
  const DashboardSummary({
    required this.todayTasks,
    required this.overdueCount,
    required this.upcomingReminders,
    required this.pendingApprovalsCount,
    required this.activeMemoriesCount,
  });

  factory DashboardSummary.fromJson(Map<String, dynamic> json) {
    final rawTasks = json['today_tasks'];
    final rawReminders = json['upcoming_reminders'];
    return DashboardSummary(
      todayTasks: rawTasks is List
          ? rawTasks
                .whereType<Map>()
                .map((item) => TaskItem.fromJson(_asStringMap(item)))
                .toList()
          : const <TaskItem>[],
      overdueCount: _asInt(json['overdue_count']),
      upcomingReminders: rawReminders is List
          ? rawReminders
                .whereType<Map>()
                .map((item) => ReminderItem.fromJson(_asStringMap(item)))
                .toList()
          : const <ReminderItem>[],
      pendingApprovalsCount: _asInt(json['pending_approvals_count']),
      activeMemoriesCount: _asInt(json['active_memories_count']),
    );
  }

  final List<TaskItem> todayTasks;
  final int overdueCount;
  final List<ReminderItem> upcomingReminders;
  final int pendingApprovalsCount;
  final int activeMemoriesCount;

  DashboardSummary copyWith({
    List<TaskItem>? todayTasks,
    int? overdueCount,
    List<ReminderItem>? upcomingReminders,
    int? pendingApprovalsCount,
    int? activeMemoriesCount,
  }) {
    return DashboardSummary(
      todayTasks: todayTasks ?? this.todayTasks,
      overdueCount: overdueCount ?? this.overdueCount,
      upcomingReminders: upcomingReminders ?? this.upcomingReminders,
      pendingApprovalsCount:
          pendingApprovalsCount ?? this.pendingApprovalsCount,
      activeMemoriesCount: activeMemoriesCount ?? this.activeMemoriesCount,
    );
  }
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

  String get displayTitle {
    final projectTitle = payload['project_title']?.toString().trim();
    if (projectTitle != null && projectTitle.isNotEmpty) {
      return projectTitle;
    }

    final title = payload['title']?.toString().trim();
    if (title != null && title.isNotEmpty) {
      if (actionType == 'delete_task') {
        return 'Delete task "$title"';
      }
      if (actionType == 'delete_reminder') {
        return 'Delete reminder "$title"';
      }
      if (actionType == 'create_reminder') {
        return 'Added reminder "$title"';
      }
      if (actionType == 'create_task') {
        return 'Added task "$title"';
      }
      return title;
    }

    final content = payload['content']?.toString().trim();
    if (content != null && content.isNotEmpty) {
      return content;
    }

    return actionType.replaceAll('_', ' ');
  }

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

  ToolStatusBadge copyWith({
    String? tool,
    String? state,
    String? summary,
  }) {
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
  });

  final String proposalId;
  final String actionType;
  final String summary;
  final bool isApprovalCard;
  final String riskLevel;
  final Map<String, dynamic> payload;
  final bool canUndo;
  final String status;

  InlineActionItem copyWith({
    String? proposalId,
    String? actionType,
    String? summary,
    bool? isApprovalCard,
    String? riskLevel,
    Map<String, dynamic>? payload,
    bool? canUndo,
    String? status,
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
    return ChatMessageItem(
      id: (json['id'] ?? '').toString(),
      conversationId: (json['conversation_id'] ?? '').toString(),
      role: (json['role'] ?? 'assistant').toString(),
      content: (json['content'] ?? '').toString(),
      metadata: rawMeta is Map ? _asStringMap(rawMeta) : null,
      createdAt: _parseDateTime(json['created_at']),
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
