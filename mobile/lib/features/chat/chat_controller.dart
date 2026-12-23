import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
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
        _preferredLanguageGetter = preferredLanguageGetter;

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
  int _speechGeneration = 0;
  int _listenGeneration = 0;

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
          'Voice input unavailable or microphone permission denied.';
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

  Future<void> loadConversations() async {
    _isLoadingConversations = true;
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.getJson('/api/v1/conversations');
      if (decoded is Map<String, dynamic>) {
        final rawItems = decoded['items'];
        if (rawItems is List) {
          _conversations = rawItems
              .whereType<Map>()
              .map(
                (item) => ConversationSummary.fromJson(
                  item.map((k, v) => MapEntry(k.toString(), v)),
                ),
              )
              .toList();
        }
      }

      if (_conversations.isNotEmpty && _activeConversation == null) {
        _activeConversation = _conversations.first;
        _isLoadingConversations = false;
        _hasLoadedConversations = true;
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

  Future<ConversationSummary?> createNewConversation({String? title}) async {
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
        throw const ApiException(
          statusCode: 500,
          code: 'INVALID_RESPONSE',
          message: 'Unexpected conversation response format',
        );
      }
      final created = ConversationSummary.fromJson(decoded);
      _conversations = <ConversationSummary>[
        created,
        ..._conversations.where((c) => c.id != created.id),
      ];
      _activeConversation = created;
      _messages = const <ChatMessageItem>[];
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
    await stopVoiceInteraction();
    _isLoadingMessages = true;
    _errorMessage = null;
    _errorCode = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.getJson('/api/v1/conversations/$id');
      if (decoded is Map<String, dynamic>) {
        final summary = ConversationSummary.fromJson(decoded);
        _activeConversation = summary;
        final rawMessages = decoded['messages'];
        if (rawMessages is List) {
          _messages = rawMessages
              .whereType<Map>()
              .map(
                (item) => ChatMessageItem.fromJson(
                  item.map((k, v) => MapEntry(k.toString(), v)),
                ),
              )
              .toList();
        } else {
          _messages = const <ChatMessageItem>[];
        }
      }
    } on ApiException catch (e) {
      _errorCode = e.code;
      _errorMessage = e.message;
    } catch (e) {
      _errorCode = 'LOAD_MESSAGES_ERROR';
      _errorMessage = e.toString();
    } finally {
      _isLoadingMessages = false;
      _safeNotify();
    }
  }

  Future<void> deleteConversation(String id) async {
    await stopVoiceInteraction();
    try {
      await _apiClient.delete('/api/v1/conversations/$id');
      _conversations = _conversations.where((c) => c.id != id).toList();
      if (_activeConversation?.id == id) {
        if (_conversations.isNotEmpty) {
          _activeConversation = _conversations.first;
          _safeNotify();
          await selectConversation(_conversations.first.id);
          return;
        }
        _activeConversation = null;
        _messages = const <ChatMessageItem>[];
      }
      _safeNotify();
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
      if (created == null) {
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
              summary: summary,
              isApprovalCard: false,
              riskLevel: '4',
              payload: payload,
              canUndo: event.data['can_undo'] == true,
              status: 'executed',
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
              summary: summary,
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
            _errorMessage =
                (event.data['message'] ?? 'Assistant stream error').toString();
            _isStreaming = false;
            rollbackOrFinalizeFailedTurn();
            _safeNotify();
            return false;
        }
      }

      updateAssistant((msg) => msg.copyWith(isStreaming: false));
      _isStreaming = false;
      _safeNotify();
      if (_autoReadReplies) {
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
      _errorMessage = 'Selected image is empty.';
      _safeNotify();
      return false;
    }

    if (picked.bytes.length > kMaxVisionImageBytes) {
      _errorCode = 'IMAGE_TOO_LARGE';
      _errorMessage = 'Image exceeds the 5 MB limit.';
      _safeNotify();
      return false;
    }

    final detectedMime = inferVisionMimeType(picked.bytes);
    if (detectedMime == null) {
      _errorCode = 'UNSUPPORTED_IMAGE_FORMAT';
      _errorMessage = 'Only JPEG, PNG, and WEBP images are supported.';
      _safeNotify();
      return false;
    }

    _errorCode = null;
    _errorMessage = null;
    _safeNotify();

    if (_activeConversation == null) {
      final created = await createNewConversation();
      if (created == null) {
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
          '[Photo · $mode] ${trimmedPrompt.isNotEmpty ? trimmedPrompt : picked.fileName}',
      metadata: null,
      createdAt: now,
    );
    final assistantPlaceholder = ChatMessageItem(
      id: assistantMsgId,
      conversationId: convId,
      role: 'assistant',
      content: 'Analyzing image...',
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
        throw const ApiException(
          statusCode: 500,
          code: 'INVALID_RESPONSE',
          message: 'Unexpected vision analysis response format',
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
            ),
          )
          .toList();
      final summaryText = result.summary.trim().isNotEmpty
          ? result.summary.trim()
          : 'Image analyzed.';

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
    }
  }

  void _updateInlineActionStatus(
    String proposalId, {
    required String status,
    bool? canUndo,
  }) {
    _messages = _messages.map((msg) {
      if (msg.inlineActions.every((item) => item.proposalId != proposalId)) {
        return msg;
      }
      final updatedActions = msg.inlineActions
          .map(
            (item) => item.proposalId == proposalId
                ? item.copyWith(status: status, canUndo: canUndo ?? item.canUndo)
                : item,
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
      _updateInlineActionStatus(
        proposalId,
        status: nextStatus,
        canUndo: canUndo,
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
      _updateInlineActionStatus(proposalId, status: 'rejected', canUndo: false);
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
      _updateInlineActionStatus(proposalId, status: 'undone', canUndo: false);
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
