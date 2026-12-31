import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/server_messages.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/utils/action_titles.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../core/voice/voice_service.dart';

class ChatController extends ChangeNotifier {
  ChatController({
    required JarvisApiClient apiClient,
    VoidCallback? onWorkspaceMutated,
    VoiceInteractionService? voiceService,
    VisionImagePicker? visionPicker,
    String Function()? preferredLanguageGetter,
  })  : _apiClient = apiClient,
        _onWorkspaceMutated = onWorkspaceMutated,
        _voiceService = voiceService ?? DeviceVoiceInteractionService(),
        _visionPicker = visionPicker ?? DeviceVisionImagePicker(),
        _preferredLanguageGetter = preferredLanguageGetter {
    unawaited(_loadReadAloud());
  }

  final JarvisApiClient _apiClient;
  final VoidCallback? _onWorkspaceMutated;
  final VoiceInteractionService _voiceService;
  final VisionImagePicker _visionPicker;
  final String Function()? _preferredLanguageGetter;

  List<ConversationSummary> _conversations = const <ConversationSummary>[];
  ConversationSummary? _activeConversation;
  List<ChatMessageItem> _messages = const <ChatMessageItem>[];
  bool _isLoadingConversations = false;
  bool _isLoadingMessages = false;
  bool _isStreaming = false;
  bool _isPickingImage = false;
  bool _isAnalyzingImage = false;
  bool _hasLoadedConversations = false;
  String? _errorMessage;
  String? _errorCode;
  final Set<String> _busyProposalIds = <String>{};
  bool _disposed = false;
  int _tempIdCounter = 0;
  bool _isListening = false;
  String _liveTranscript = '';
  String? _voiceErrorMessage;
  String? _speakingMessageId;
  bool _autoReadReplies = false;

  /// While nobody sees the replies, none is read aloud.
  bool isOutOfSight = false;

  /// Something was written elsewhere while a reply came in here.
  bool _isStale = false;
  int _speechGeneration = 0;
  int _listenGeneration = 0;

  int _conversationTotal = 0;
  int _conversationListGeneration = 0;
  bool _isLoadingMoreConversations = false;
  String? _moreConversationsError;

  bool _hasMoreMessages = false;
  bool _isLoadingOlder = false;
  String? _olderMessagesError;
  // Replies are applied only while these still match the value they started with.
  int _messagesGeneration = 0;
  int _selectionCount = 0;
  int _olderGeneration = 0;
  String? _selectingId;

  bool get hasMoreConversations => _conversations.length < _conversationTotal;
  bool get isLoadingMoreConversations => _isLoadingMoreConversations;
  String? get moreConversationsError => _moreConversationsError;
  bool get hasMoreMessages => _hasMoreMessages;
  bool get isLoadingOlder => _isLoadingOlder;
  String? get olderMessagesError => _olderMessagesError;

  List<ConversationSummary> get conversations =>
      List<ConversationSummary>.unmodifiable(_conversations);
  ConversationSummary? get activeConversation => _activeConversation;
  List<ChatMessageItem> get messages =>
      List<ChatMessageItem>.unmodifiable(_messages);
  bool get isLoadingConversations => _isLoadingConversations;
  bool get isLoadingMessages => _isLoadingMessages;
  bool get isStreaming => _isStreaming;
  bool get isAnalyzingImage => _isAnalyzingImage;
  bool get hasLoadedConversations => _hasLoadedConversations;
  String? get errorMessage => _errorMessage;
  String? get errorCode => _errorCode;
  Set<String> get busyProposalIds => Set<String>.unmodifiable(_busyProposalIds);
  bool get isListening => _isListening;
  String get liveTranscript => _liveTranscript;
  String? get voiceErrorMessage => _voiceErrorMessage;
  String? get speakingMessageId => _speakingMessageId;
  bool get autoReadReplies => _autoReadReplies;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_voiceService.dispose());
    super.dispose();
  }

  Future<void> _loadReadAloud() async {
    try {
      if (await _apiClient.storage.readReadAloud()) {
        _autoReadReplies = true;
        _safeNotify();
      }
    } catch (_) {
      // It is off then.
    }
  }

  void clearVoiceError() {
    if (_voiceErrorMessage == null) {
      return;
    }
    _voiceErrorMessage = null;
    _safeNotify();
  }

  Future<void> toggleAutoReadReplies() async {
    _autoReadReplies = !_autoReadReplies;
    _safeNotify();
    unawaited(
      _apiClient.storage.writeReadAloud(_autoReadReplies).catchError((_) {}),
    );
    if (!_autoReadReplies && _speakingMessageId != null) {
      await stopSpeaking();
    }
  }

  Future<void> toggleListening({
    void Function(String transcript)? onTranscript,
    VoidCallback? onCleared,
  }) async {
    if (_isListening) {
      await stopListening();
      return;
    }

    if (_speakingMessageId != null) {
      await stopSpeaking();
    }

    final listenGen = ++_listenGeneration;
    final available = await _voiceService.initializeSpeech();
    if (_disposed || listenGen != _listenGeneration) {
      return;
    }
    if (!available) {
      _isListening = false;
      _voiceErrorMessage =
          tr('Voice input unavailable or microphone permission denied.', 'Suara tidak tersedia, atau izin mikrofon belum diberikan.');
      _safeNotify();
      return;
    }

    _voiceErrorMessage = null;
    _liveTranscript = '';
    _isListening = true;
    _safeNotify();

    final lang = _preferredLanguageGetter?.call() ?? 'id';
    final localeId = lang.toLowerCase().startsWith('en') ? 'en_US' : 'id_ID';

    await _voiceService.startListening(
      localeId: localeId,
      onResult: (recognizedWords, finalResult) {
        if (_disposed || listenGen != _listenGeneration) {
          return;
        }
        _liveTranscript = recognizedWords;
        onTranscript?.call(recognizedWords);
        if (finalResult) {
          _isListening = false;
        }
        _safeNotify();
      },
      onError: (message) {
        if (_disposed || listenGen != _listenGeneration) {
          return;
        }
        _isListening = false;
        _voiceErrorMessage = message;
        _safeNotify();
      },
      onStatusChanged: (listening) {
        if (_disposed || listenGen != _listenGeneration) {
          return;
        }
        if (_isListening != listening) {
          _isListening = listening;
          _safeNotify();
        }
      },
    );
  }

  Future<void> stopListening() async {
    _listenGeneration++;
    if (!_isListening) {
      return;
    }
    _isListening = false;
    await _voiceService.stopListening();
    _safeNotify();
  }

  Future<void> cancelListening() async {
    _listenGeneration++;
    _isListening = false;
    _liveTranscript = '';
    await _voiceService.cancelListening();
    _safeNotify();
  }

  Future<void> speakMessage(ChatMessageItem message) async {
    if (_speakingMessageId == message.id) {
      await stopSpeaking();
      return;
    }
    if (_isListening) {
      await stopListening();
    }
    final cleaned = sanitizeTextForSpeech(message.content);
    if (cleaned.isEmpty) {
      return;
    }

    final generation = ++_speechGeneration;
    await _voiceService.stopSpeaking();
    if (_disposed || generation != _speechGeneration) {
      return;
    }
    _speakingMessageId = message.id;
    _safeNotify();

    final languageCode = _preferredLanguageGetter?.call() ?? 'id';
    await _voiceService.speak(
      cleaned,
      languageCode: languageCode,
      onComplete: () {
        if (!_disposed && generation == _speechGeneration) {
          _speakingMessageId = null;
          _safeNotify();
        }
      },
    );
  }

  Future<void> stopSpeaking() async {
    _speechGeneration++;
    _speakingMessageId = null;
    await _voiceService.stopSpeaking();
    _safeNotify();
  }

  Future<void> stopVoiceInteraction() async {
    if (_isListening) {
      await stopListening();
    }
    if (_speakingMessageId != null) {
      await stopSpeaking();
    }
  }

  void clearError() {
    if (_errorMessage == null && _errorCode == null) {
      return;
    }
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();
  }

  List<ConversationSummary> _parseConversations(List<dynamic> rawItems) {
    return rawItems
        .whereType<Map>()
        .map(
          (item) => ConversationSummary.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  List<ChatMessageItem> _parseMessages(Object? rawMessages) {
    if (rawMessages is! List) {
      return const <ChatMessageItem>[];
    }
    return rawMessages
        .whereType<Map>()
        .map(
          (item) => ChatMessageItem.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  /// Forgets the paging state of the messages that are about to be replaced.
  void _resetOlderMessages({bool hasMore = false}) {
    _olderGeneration++;
    _hasMoreMessages = hasMore;
    _isLoadingOlder = false;
    _olderMessagesError = null;
  }

  /// Drops any message reply still in flight and empties the message list.
  void _clearMessages() {
    _messagesGeneration++;
    _selectingId = null;
    _isLoadingMessages = false;
    _messages = const <ChatMessageItem>[];
    _resetOlderMessages();
  }

  Future<void> loadConversations() async {
    _conversationListGeneration++;
    _moreConversationsError = null;
    _isLoadingConversations = true;
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.getJson('/api/v1/conversations');
      if (decoded is Map<String, dynamic>) {
        final rawItems = decoded['items'];
        if (rawItems is List) {
          _conversations = _parseConversations(rawItems);
          final total = decoded['total'];
          _conversationTotal = total is int ? total : _conversations.length;
        }
      }

      if (_conversations.isNotEmpty &&
          _activeConversation == null &&
          _selectingId == null) {
        _activeConversation = _conversations.first;
        _isLoadingConversations = false;
        _hasLoadedConversations = true;
        // Its messages follow. A message sent before they arrive would be
        // replaced by them.
        _isLoadingMessages = true;
        _safeNotify();
        await selectConversation(_conversations.first.id);
        return;
      }
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
    } catch (e) {
      _errorCode = 'LOAD_CONVERSATIONS_ERROR';
      _errorMessage = e.toString();
    } finally {
      _isLoadingConversations = false;
      _hasLoadedConversations = true;
      _safeNotify();
    }
  }

  void _catchUp() {
    if (_isStale && !_disposed) {
      unawaited(refresh());
    }
  }

  /// Shows what was written in this conversation elsewhere, such as in the
  /// voice panel, without a sign of loading. What cannot be loaded stays.
  Future<void> refresh() async {
    if (!_hasLoadedConversations || _isLoadingConversations) {
      // The first load brings all of it.
      return;
    }
    if (_isStreaming || _isAnalyzingImage) {
      _isStale = true;
      return;
    }
    _isStale = false;
    final active = _activeConversation?.id;
    if (active == null) {
      await loadConversations();
      return;
    }
    final before = _messages;
    final generation = _messagesGeneration;
    final listGeneration = _conversationListGeneration;
    try {
      final (list, conversation) = await (
        _apiClient.getJson('/api/v1/conversations'),
        _apiClient.getJson('/api/v1/conversations/$active'),
      ).wait;
      if (_disposed) {
        return;
      }
      if (listGeneration == _conversationListGeneration &&
          list is Map<String, dynamic> &&
          list['items'] is List) {
        _conversations = _parseConversations(list['items'] as List);
        final total = list['total'];
        _conversationTotal = total is int ? total : _conversations.length;
      }
      if (generation == _messagesGeneration &&
          identical(before, _messages) &&
          conversation is Map<String, dynamic>) {
        _activeConversation = ConversationSummary.fromJson(conversation);
        _messages = _parseMessages(conversation['messages']);
        _resetOlderMessages(hasMore: conversation['has_more'] == true);
      }
      _safeNotify();
    } catch (_) {
      // The next load tries again.
    }
  }

  /// Opens the conversation [id] with everything that was written in it.
  Future<void> showConversation(String id) async {
    if (_activeConversation?.id == id && _hasLoadedConversations) {
      await refresh();
      return;
    }
    final messages = selectConversation(id);
    if (!_isLoadingConversations) {
      await loadConversations();
    }
    await messages;
  }

  Future<void> loadMoreConversations() async {
    if (_isLoadingMoreConversations || !hasMoreConversations) {
      return;
    }
    final generation = _conversationListGeneration;
    _isLoadingMoreConversations = true;
    _moreConversationsError = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.getJson(
        '/api/v1/conversations?offset=${_conversations.length}',
      );
      if (decoded is! Map<String, dynamic> || decoded['items'] is! List) {
        throw ApiException(
          statusCode: 500,
          code: 'INVALID_RESPONSE',
          message: tr('Unexpected conversation list format', 'Daftar percakapan tidak bisa dibaca'),
        );
      }
      // A reload or deletion since the request moved the page boundaries.
      if (generation == _conversationListGeneration) {
        final known = _conversations.map((c) => c.id).toSet();
        _conversations = <ConversationSummary>[
          ..._conversations,
          ..._parseConversations(decoded['items'] as List)
              .where((c) => known.add(c.id)),
        ];
        final total = decoded['total'];
        _conversationTotal = total is int ? total : _conversations.length;
      }
    } on ApiException catch (e) {
      _moreConversationsError = e.message;
    } catch (e) {
      _moreConversationsError = e.toString();
    } finally {
      _isLoadingMoreConversations = false;
      _safeNotify();
    }
  }

  Future<ConversationSummary?> createNewConversation({String? title}) async {
    final selection = ++_selectionCount;
    await stopVoiceInteraction();
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.postJson(
        '/api/v1/conversations',
        body: title != null && title.trim().isNotEmpty
            ? <String, dynamic>{'title': title.trim()}
            : <String, dynamic>{},
      );
      if (decoded is! Map<String, dynamic>) {
        throw ApiException(
          statusCode: 500,
          code: 'INVALID_RESPONSE',
          message: tr('Unexpected conversation response format', 'Percakapan tidak bisa dibaca'),
        );
      }
      final created = ConversationSummary.fromJson(decoded);
      if (_conversations.every((c) => c.id != created.id)) {
        _conversationTotal++;
      }
      _conversations = <ConversationSummary>[
        created,
        ..._conversations.where((c) => c.id != created.id),
      ];
      // A conversation chosen while this one was being created stays open.
      if (selection == _selectionCount) {
        _activeConversation = created;
        _clearMessages();
      }
      _safeNotify();
      return created;
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
      _safeNotify();
      return null;
    } catch (e) {
      _errorCode = 'CREATE_CONVERSATION_ERROR';
      _errorMessage = e.toString();
      _safeNotify();
      return null;
    }
  }

  Future<void> selectConversation(String id) async {
    final generation = ++_messagesGeneration;
    _selectionCount++;
    _selectingId = id;
    await stopVoiceInteraction();
    if (generation != _messagesGeneration) {
      return;
    }
    _isLoadingMessages = true;
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.getJson('/api/v1/conversations/$id');
      if (generation != _messagesGeneration) {
        return;
      }
      if (decoded is Map<String, dynamic>) {
        _activeConversation = ConversationSummary.fromJson(decoded);
        _messages = _parseMessages(decoded['messages']);
        _resetOlderMessages(hasMore: decoded['has_more'] == true);
      }
    } on ApiException catch (e) {
      if (generation == _messagesGeneration) {
        _errorCode = e.code;
        _errorMessage = e.message;
      }
    } catch (e) {
      if (generation == _messagesGeneration) {
        _errorCode = 'LOAD_MESSAGES_ERROR';
        _errorMessage = e.toString();
      }
    } finally {
      if (generation == _messagesGeneration) {
        _selectingId = null;
        _isLoadingMessages = false;
        _safeNotify();
      }
    }
  }

  Future<void> loadOlderMessages() async {
    final conversationId = _activeConversation?.id;
    if (conversationId == null ||
        !_hasMoreMessages ||
        _isLoadingOlder ||
        _isLoadingMessages ||
        _messages.isEmpty) {
      return;
    }
    final generation = _messagesGeneration;
    final olderGeneration = _olderGeneration;
    final before = Uri.encodeQueryComponent(_messages.first.id);
    _isLoadingOlder = true;
    _olderMessagesError = null;
    _safeNotify();

    // False once the user has moved on from the messages this page belongs to.
    bool isCurrent() =>
        generation == _messagesGeneration &&
        olderGeneration == _olderGeneration;

    try {
      final decoded = await _apiClient.getJson(
        '/api/v1/conversations/$conversationId?before=$before',
      );
      if (decoded is! Map<String, dynamic>) {
        throw ApiException(
          statusCode: 500,
          code: 'INVALID_RESPONSE',
          message: tr('Unexpected message page format', 'Pesan tidak bisa dibaca'),
        );
      }
      if (isCurrent()) {
        final known = _messages.map((m) => m.id).toSet();
        _messages = <ChatMessageItem>[
          ..._parseMessages(decoded['messages']).where((m) => known.add(m.id)),
          ..._messages,
        ];
        _hasMoreMessages = decoded['has_more'] == true;
      }
    } on ApiException catch (e) {
      if (isCurrent()) {
        _olderMessagesError = e.message;
      }
    } catch (e) {
      if (isCurrent()) {
        _olderMessagesError = e.toString();
      }
    } finally {
      // A replaced message list has already reset the flag for its own requests.
      if (olderGeneration == _olderGeneration) {
        _isLoadingOlder = false;
        _safeNotify();
      }
    }
  }

  Future<void> deleteConversation(String id) async {
    await stopVoiceInteraction();
    try {
      await _apiClient.delete('/api/v1/conversations/$id');
      _conversationListGeneration++;
      final remaining = _conversations.where((c) => c.id != id).toList();
      if (remaining.length < _conversations.length && _conversationTotal > 0) {
        _conversationTotal--;
      }
      _conversations = remaining;

      final wasActive = _activeConversation?.id == id;
      final wasSelecting = _selectingId == id;
      String? next;
      if (wasActive || wasSelecting) {
        final keepsOtherSelection = _selectingId != null && !wasSelecting;
        if (wasActive) {
          _activeConversation = null;
          if (keepsOtherSelection) {
            _messages = const <ChatMessageItem>[];
            _resetOlderMessages();
          } else {
            _clearMessages();
          }
        } else {
          _messagesGeneration++;
          _selectingId = null;
          _isLoadingMessages = false;
        }
        if (wasActive && !keepsOtherSelection && remaining.isNotEmpty) {
          _activeConversation = remaining.first;
          next = remaining.first.id;
        }
      }
      _safeNotify();

      if (remaining.isEmpty && hasMoreConversations) {
        await loadConversations();
      } else if (next != null) {
        await selectConversation(next);
      }
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
      _safeNotify();
    } catch (e) {
      _errorCode = 'DELETE_CONVERSATION_ERROR';
      _errorMessage = e.toString();
      _safeNotify();
    }
  }

  /// Applies the server's title and moves the conversation to the front.
  void _markConversationUsed(String id, String title) {
    final index = _conversations.indexWhere((c) => c.id == id);
    final current = index >= 0
        ? _conversations[index]
        : (_activeConversation?.id == id ? _activeConversation : null);
    if (current == null) {
      return;
    }
    final now = DateTime.now().toUtc();
    final updated = ConversationSummary(
      id: id,
      title: title,
      lastMessageAt: now,
      createdAt: current.createdAt,
      updatedAt: now,
    );
    if (index >= 0) {
      _conversations = <ConversationSummary>[
        updated,
        ..._conversations.where((c) => c.id != id),
      ];
    }
    if (_activeConversation?.id == id) {
      _activeConversation = updated;
    }
  }

  Future<bool> sendMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _isStreaming || _isAnalyzingImage) {
      return false;
    }

    await stopVoiceInteraction();
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    if (_activeConversation == null) {
      final created = await createNewConversation();
      if (created == null || _activeConversation?.id != created.id) {
        return false;
      }
    }

    final convId = _activeConversation!.id;
    final now = DateTime.now().toUtc();
    var userMsgId = 'local-user-${++_tempIdCounter}';
    var assistantMsgId = 'local-assistant-${++_tempIdCounter}';

    final userMessage = ChatMessageItem(
      id: userMsgId,
      conversationId: convId,
      role: 'user',
      content: trimmed,
      metadata: null,
      createdAt: now,
    );
    final assistantPlaceholder = ChatMessageItem(
      id: assistantMsgId,
      conversationId: convId,
      role: 'assistant',
      content: '',
      metadata: null,
      createdAt: now,
      isStreaming: true,
    );

    _messages = <ChatMessageItem>[
      ..._messages,
      userMessage,
      assistantPlaceholder,
    ];
    _isStreaming = true;
    _safeNotify();

    var receivedStreamOutput = false;

    void updateAssistant(
      ChatMessageItem Function(ChatMessageItem current) transform,
    ) {
      _messages = _messages
          .map((msg) => msg.id == assistantMsgId ? transform(msg) : msg)
          .toList();
    }

    void rollbackOrFinalizeFailedTurn() {
      if (!receivedStreamOutput) {
        _messages = _messages
            .where((msg) => msg.id != userMsgId && msg.id != assistantMsgId)
            .toList();
      } else {
        updateAssistant((msg) => msg.copyWith(isStreaming: false));
      }
    }

    try {
      await for (final event in _apiClient.streamChatMessage(convId, trimmed)) {
        switch (event.event) {
          case 'message_start':
            final serverUserId = event.data['user_message_id']?.toString();
            final serverAssistantId =
                event.data['assistant_message_id']?.toString();
            if (serverUserId != null && serverUserId.isNotEmpty) {
              final oldUserId = userMsgId;
              userMsgId = serverUserId;
              _messages = _messages
                  .map(
                    (msg) =>
                        msg.id == oldUserId ? msg.copyWith(id: userMsgId) : msg,
                  )
                  .toList();
            }
            if (serverAssistantId != null && serverAssistantId.isNotEmpty) {
              final oldAssistantId = assistantMsgId;
              assistantMsgId = serverAssistantId;
              _messages = _messages
                  .map(
                    (msg) => msg.id == oldAssistantId
                        ? msg.copyWith(id: assistantMsgId)
                        : msg,
                  )
                  .toList();
            }
            final title = event.data['title']?.toString().trim();
            if (title != null && title.isNotEmpty) {
              _markConversationUsed(convId, title);
            }
            _safeNotify();

          case 'tool_status':
            receivedStreamOutput = true;
            final tool = (event.data['tool'] ?? '').toString();
            final state = (event.data['state'] ?? 'running').toString();
            final summary = (event.data['summary'] ?? '').toString();
            if (tool.isNotEmpty) {
              updateAssistant((msg) {
                final updated = List<ToolStatusBadge>.from(msg.toolStatuses);
                final existingIndex = updated.indexWhere((b) => b.tool == tool);
                final badge = ToolStatusBadge(
                  tool: tool,
                  state: state,
                  summary: summary,
                );
                if (existingIndex >= 0) {
                  updated[existingIndex] = badge;
                } else {
                  updated.add(badge);
                }
                return msg.copyWith(toolStatuses: updated);
              });
              _safeNotify();
            }

          case 'token':
            final delta = event.data['delta']?.toString() ?? '';
            if (delta.isNotEmpty) {
              receivedStreamOutput = true;
              updateAssistant(
                (msg) => msg.copyWith(content: '${msg.content}$delta'),
              );
              _safeNotify();
            }

          case 'action_executed':
            receivedStreamOutput = true;
            final proposalId = (event.data['proposal_id'] ?? '').toString();
            final actionType = (event.data['action_type'] ?? '').toString();
            final summary = (event.data['summary'] ?? actionType).toString();
            final rawPayload = event.data['payload'];
            final payload = rawPayload is Map
                ? rawPayload.map((k, v) => MapEntry(k.toString(), v))
                : <String, dynamic>{};
            final item = InlineActionItem(
              proposalId: proposalId,
              actionType: actionType,
              summary: featureActionTitle(actionType, payload) ?? summary,
              isApprovalCard: false,
              riskLevel: '4',
              payload: payload,
              canUndo: event.data['can_undo'] == true,
              status: 'executed',
              result: _parseResult(event.data['result']),
            );
            updateAssistant((msg) {
              final next = List<InlineActionItem>.from(msg.inlineActions)
                ..add(item);
              return msg.copyWith(inlineActions: next);
            });
            _safeNotify();
            _onWorkspaceMutated?.call();

          case 'action_proposal':
            receivedStreamOutput = true;
            final proposalId = (event.data['proposal_id'] ?? '').toString();
            final actionType = (event.data['action_type'] ?? '').toString();
            final riskLevel = (event.data['risk_level'] ?? '3').toString();
            final summary = (event.data['summary'] ?? actionType).toString();
            final rawPayload = event.data['payload'];
            final payload = rawPayload is Map
                ? rawPayload.map((k, v) => MapEntry(k.toString(), v))
                : <String, dynamic>{};
            final item = InlineActionItem(
              proposalId: proposalId,
              actionType: actionType,
              summary: featureActionTitle(actionType, payload) ?? summary,
              isApprovalCard: true,
              riskLevel: riskLevel,
              payload: payload,
              canUndo: false,
              status: 'pending',
            );
            updateAssistant((msg) {
              final next = List<InlineActionItem>.from(msg.inlineActions)
                ..add(item);
              return msg.copyWith(inlineActions: next);
            });
            _safeNotify();
            _onWorkspaceMutated?.call();

          case 'done':
            final usage = event.data['usage'];
            updateAssistant((msg) {
              final mergedMeta = <String, dynamic>{
                ...?msg.metadata,
                if (usage is Map)
                  'usage': usage.map((k, v) => MapEntry(k.toString(), v)),
              };
              return msg.copyWith(
                isStreaming: false,
                metadata: mergedMeta.isEmpty ? msg.metadata : mergedMeta,
              );
            });
            _safeNotify();

          case 'error':
            _errorCode = (event.data['code'] ?? 'STREAM_ERROR').toString();
            _errorMessage = serverMessage(
              _errorCode!,
              (event.data['message'] ?? tr('Assistant stream error', 'Jawaban terputus')).toString(),
            );
            if (event.data['reason'] == 'network') {
              _errorMessage = tr(
                'The AI model cannot be reached. Check the internet connection of this phone, then try again.',
                'Model AI tidak bisa dihubungi. Periksa koneksi internet HP ini, lalu coba lagi.',
              );
            }
            _isStreaming = false;
            rollbackOrFinalizeFailedTurn();
            _safeNotify();
            return false;
        }
      }

      updateAssistant((msg) => msg.copyWith(isStreaming: false));
      _isStreaming = false;
      _safeNotify();
      if (_autoReadReplies && !isOutOfSight) {
        final finalAssistant = _messages.cast<ChatMessageItem?>().firstWhere(
          (msg) => msg != null && msg.id == assistantMsgId,
          orElse: () => null,
        );
        if (finalAssistant != null &&
            finalAssistant.content.trim().isNotEmpty) {
          unawaited(speakMessage(finalAssistant));
        }
      }
      return true;
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
      _isStreaming = false;
      rollbackOrFinalizeFailedTurn();
      _safeNotify();
      return false;
    } catch (e) {
      _errorCode = 'STREAM_ERROR';
      _errorMessage = e.toString();
      _isStreaming = false;
      rollbackOrFinalizeFailedTurn();
      _safeNotify();
      return false;
    } finally {
      _catchUp();
    }
  }

  Future<bool> analyzePickedImage({
    required VisionImageSource source,
    String mode = 'auto',
    String? prompt,
  }) async {
    if (_isStreaming || _isAnalyzingImage || _isPickingImage) {
      return false;
    }

    _isPickingImage = true;
    PickedVisionImage? picked;
    try {
      await stopVoiceInteraction();
      picked = await _visionPicker.pickImage(source);
    } catch (e) {
      _errorCode = 'IMAGE_PICK_ERROR';
      _errorMessage = e.toString();
      _safeNotify();
      return false;
    } finally {
      _isPickingImage = false;
    }

    if (picked == null) {
      return false;
    }

    if (picked.bytes.isEmpty) {
      _errorCode = 'EMPTY_IMAGE';
      _errorMessage = tr('Selected image is empty.', 'Gambar yang dipilih kosong.');
      _safeNotify();
      return false;
    }

    if (picked.bytes.length > kMaxVisionImageBytes) {
      _errorCode = 'IMAGE_TOO_LARGE';
      _errorMessage = tr('Image exceeds the 5 MB limit.', 'Gambar lebih besar dari 5 MB.');
      _safeNotify();
      return false;
    }

    final detectedMime = inferVisionMimeType(picked.bytes);
    if (detectedMime == null) {
      _errorCode = 'UNSUPPORTED_IMAGE_FORMAT';
      _errorMessage = tr('Only JPEG, PNG, and WEBP images are supported.', 'Hanya gambar JPEG, PNG, dan WEBP yang didukung.');
      _safeNotify();
      return false;
    }

    _errorCode = null;
    _errorMessage = null;
    _safeNotify();

    if (_activeConversation == null) {
      final created = await createNewConversation();
      if (created == null || _activeConversation?.id != created.id) {
        return false;
      }
    }

    final convId = _activeConversation!.id;
    final trimmedPrompt = prompt?.trim() ?? '';
    final now = DateTime.now().toUtc();
    final userMsgId = 'local-vision-user-${++_tempIdCounter}';
    final assistantMsgId = 'local-vision-assistant-${++_tempIdCounter}';

    final userMessage = ChatMessageItem(
      id: userMsgId,
      conversationId: convId,
      role: 'user',
      content:
          tr('[Photo · $mode] ${trimmedPrompt.isNotEmpty ? trimmedPrompt : picked.fileName}', '[Foto · $mode] ${trimmedPrompt.isNotEmpty ? trimmedPrompt : picked.fileName}'),
      metadata: null,
      createdAt: now,
    );
    final assistantPlaceholder = ChatMessageItem(
      id: assistantMsgId,
      conversationId: convId,
      role: 'assistant',
      content: tr('Analyzing image...', 'Memeriksa gambar...'),
      metadata: null,
      createdAt: now,
      isStreaming: true,
    );

    _messages = <ChatMessageItem>[
      ..._messages,
      userMessage,
      assistantPlaceholder,
    ];
    _isAnalyzingImage = true;
    _safeNotify();

    void rollbackPlaceholder() {
      _messages = _messages
          .where((msg) => msg.id != userMsgId && msg.id != assistantMsgId)
          .toList();
    }

    try {
      final decoded = await _apiClient.postJson(
        '/api/v1/vision/analyze',
        body: <String, dynamic>{
          'image_base64': base64Encode(picked.bytes),
          'mime_type': detectedMime,
          'mode': mode,
          if (trimmedPrompt.isNotEmpty) 'prompt': trimmedPrompt,
          'conversation_id': convId,
          'create_proposals': true,
        },
        timeout: _apiClient.startupTimeout,
      );
      if (decoded is! Map<String, dynamic>) {
        throw ApiException(
          statusCode: 500,
          code: 'INVALID_RESPONSE',
          message: tr('Unexpected vision analysis response format', 'Hasil pemeriksaan gambar tidak bisa dibaca'),
        );
      }
      final result = VisionAnalyzeResult.fromJson(decoded);
      final inlineActions = result.proposals
          .map(
            (proposal) => InlineActionItem(
              proposalId: proposal.id,
              actionType: proposal.actionType,
              summary: proposal.displayTitle,
              isApprovalCard: true,
              riskLevel: proposal.riskLevel,
              payload: proposal.payload,
              canUndo: proposal.canUndo,
              status: proposal.status,
              result: proposal.result,
            ),
          )
          .toList();
      final summaryText = result.summary.trim().isNotEmpty
          ? result.summary.trim()
          : tr('Image analyzed.', 'Gambar sudah diperiksa.');

      _messages = _messages
          .map(
            (msg) => msg.id == assistantMsgId
                ? msg.copyWith(
                    content: summaryText,
                    isStreaming: false,
                    inlineActions: inlineActions,
                  )
                : msg,
          )
          .toList();

      if (result.proposals.isNotEmpty) {
        _onWorkspaceMutated?.call();
      }
      return true;
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
      rollbackPlaceholder();
      return false;
    } catch (e) {
      _errorCode = 'VISION_ANALYZE_ERROR';
      _errorMessage = e.toString();
      rollbackPlaceholder();
      return false;
    } finally {
      _isAnalyzingImage = false;
      _safeNotify();
      _catchUp();
    }
  }

  static Map<String, dynamic>? _parseResult(Object? raw) => raw is Map
      ? raw.map((k, v) => MapEntry(k.toString(), v))
      : null;

  /// Shows the title the created task or reminder was saved with.
  void renameCreatedItem(String proposalId, String title) {
    _updateInlineAction(
      proposalId,
      (item) => item.copyWith(
        result: CreatedItem.renameResult(item.actionType, item.result, title),
      ),
    );
    _safeNotify();
  }

  void _updateInlineAction(
    String proposalId,
    InlineActionItem Function(InlineActionItem item) update,
  ) {
    _messages = _messages.map((msg) {
      if (msg.inlineActions.every((item) => item.proposalId != proposalId)) {
        return msg;
      }
      final updatedActions = msg.inlineActions
          .map(
            (item) => item.proposalId == proposalId ? update(item) : item,
          )
          .toList();
      return msg.copyWith(inlineActions: updatedActions);
    }).toList();
  }

  Future<void> approveInlineAction(
    String proposalId, {
    Map<String, dynamic>? payloadOverride,
  }) async {
    if (_busyProposalIds.contains(proposalId)) {
      return;
    }
    _busyProposalIds.add(proposalId);
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.postJson(
        '/api/v1/actions/$proposalId/approve',
        body: payloadOverride != null
            ? <String, dynamic>{'payload_override': payloadOverride}
            : null,
      );
      final nextStatus = decoded is Map<String, dynamic>
          ? (decoded['status'] ?? 'executed').toString()
          : 'executed';
      final canUndo = decoded is Map<String, dynamic>
          ? decoded['can_undo'] == true
          : false;
      final result = decoded is Map<String, dynamic>
          ? _parseResult(decoded['result'])
          : null;
      _updateInlineAction(
        proposalId,
        (item) => item.copyWith(
          status: nextStatus,
          canUndo: canUndo,
          result: result,
        ),
      );
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
    } catch (e) {
      _errorCode = 'APPROVE_ACTION_ERROR';
      _errorMessage = e.toString();
    } finally {
      _busyProposalIds.remove(proposalId);
      _safeNotify();
    }
  }

  Future<void> rejectInlineAction(String proposalId, {String? reason}) async {
    if (_busyProposalIds.contains(proposalId)) {
      return;
    }
    _busyProposalIds.add(proposalId);
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    try {
      await _apiClient.postJson(
        '/api/v1/actions/$proposalId/reject',
        body: reason != null && reason.trim().isNotEmpty
            ? <String, dynamic>{'reason': reason.trim()}
            : null,
      );
      _updateInlineAction(
        proposalId,
        (item) => item.copyWith(status: 'rejected', canUndo: false),
      );
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
    } catch (e) {
      _errorCode = 'REJECT_ACTION_ERROR';
      _errorMessage = e.toString();
    } finally {
      _busyProposalIds.remove(proposalId);
      _safeNotify();
    }
  }

  Future<void> undoInlineAction(String proposalId) async {
    if (_busyProposalIds.contains(proposalId)) {
      return;
    }
    _busyProposalIds.add(proposalId);
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    try {
      await _apiClient.postJson('/api/v1/actions/$proposalId/undo');
      _updateInlineAction(
        proposalId,
        (item) => item.copyWith(status: 'undone', canUndo: false),
      );
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
    } catch (e) {
      _errorCode = 'UNDO_ACTION_ERROR';
      _errorMessage = e.toString();
    } finally {
      _busyProposalIds.remove(proposalId);
      _safeNotify();
    }
  }
}
