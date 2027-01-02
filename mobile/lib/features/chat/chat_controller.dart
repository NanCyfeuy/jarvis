import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../finance/finance_controller.dart';
import '../../core/utils/action_titles.dart';
import '../../core/utils/action_labels.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/server_messages.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/storage/token_storage.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../core/voice/speech_settings.dart';
import '../../core/voice/spoken_decision.dart';
import '../../core/voice/voice_service.dart';
import 'spoken_reply.dart';

/// The [summary] of the server is only for actions that came without a payload,
/// and never one that only holds the raw name of the action.
String _titleOf(
  String actionType,
  Map<String, dynamic> payload,
  String summary,
) {
  if (payload.isNotEmpty) {
    return actionTitle(actionType, payload);
  }
  final isRaw =
      summary == 'Executed $actionType' || summary == 'Proposed $actionType';
  return featureActionTitle(actionType, payload) ??
      (isRaw || summary.isEmpty ? actionName(actionType) : summary);
}

/// An ID for a message, made here so that its reply can be stopped before the
/// server has answered.
String _newMessageId() {
  final random = Random.secure();
  final hex = [
    for (var i = 0; i < 16; i++)
      switch (random.nextInt(256)) {
        final byte when i == 6 => byte & 0x0f | 0x40,
        final byte when i == 8 => byte & 0x3f | 0x80,
        final byte => byte,
      }.toRadixString(16).padLeft(2, '0'),
  ].join();
  return [
    for (final (start, end) in const [(0, 8), (8, 12), (12, 16), (16, 20), (20, 32)])
      hex.substring(start, end),
  ].join('-');
}

/// How many photos go with one message, as on the server.
const kMostPhotos = 5;

/// How many photos are kept in memory. The server has all of them.
const _mostPhotosInMemory = 30;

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
    speechSettings.addListener(_onSpeechSettings);
    unawaited(loadSpeechSettings(_apiClient.storage));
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
  bool _isAwaitingAnswer = false;
  Timer? _answerLimit;

  /// Whether the last message was spoken.
  bool _isSpokenTurn = false;
  String? _interruptedMessageId;
  Timer? _interruption;

  /// While nobody sees the replies, none is read aloud and nothing listens.
  bool isOutOfSight = false;

  /// Something was written elsewhere while a reply came in here.
  bool _isStale = false;

  /// Counts the messages, so that a stopped one changes nothing any more.
  int _turn = 0;
  String? _turnMessageId;
  List<PickedVisionImage> _attached = const [];
  List<PickedVisionImage> _sent = const [];
  final Map<String, Uint8List> _photos = {};

  /// What the message on its way takes the place of, to be put back when
  /// nothing comes of it.
  List<ChatMessageItem> _replaced = const [];
  bool _isRetry = false;

  /// The photos that go with the next message.
  List<PickedVisionImage> get attachedPhotos => _attached;

  /// The photo [id] of a message, when it does not have to be loaded.
  Uint8List? photoInMemory(String id) => _photos[id];

  Future<Uint8List> loadPhoto(String conversationId, String id) async {
    if (_photos[id] case final bytes?) {
      return bytes;
    }
    final answer = await _apiClient.getBytes(
      '/api/v1/conversations/$conversationId/images/$id',
    );
    _keepPhoto(id, answer.bytes);
    return answer.bytes;
  }

  void _keepPhoto(String id, Uint8List bytes) {
    _photos[id] = bytes;
    if (_photos.length > _mostPhotosInMemory) {
      _photos.remove(_photos.keys.first);
    }
  }

  /// Whether a reply is on its way.
  bool get isReplying => _isStreaming || _isAnalyzingImage;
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

  /// Where the settings of the voice are kept.
  TokenStorage get storage => _apiClient.storage;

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

  /// Whether it listens for an approval or a refusal.
  bool get isAwaitingAnswer => _isAwaitingAnswer;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _answerLimit?.cancel();
    _interruption?.cancel();
    speechSettings.removeListener(_onSpeechSettings);
    unawaited(_voiceService.dispose());
    super.dispose();
  }

  void _onSpeechSettings() {
    if (speechSettings.value.replies == SpokenReplies.never &&
        _speakingMessageId != null) {
      unawaited(stopSpeaking());
    }
    _safeNotify();
  }

  void clearVoiceError() {
    if (_voiceErrorMessage == null) {
      return;
    }
    _voiceErrorMessage = null;
    _safeNotify();
  }

  void Function(String transcript)? _onTranscript;
  VoidCallback? _onSpoken;

  String? get _appCode => _preferredLanguageGetter?.call();

  /// `ID` or `EN`.
  String get listeningCode =>
      listeningLocale(_appCode).substring(0, 2).toUpperCase();

  /// Listens anew in the other language.
  Future<void> switchListeningLanguage() async {
    if (!_isListening || _isAwaitingAnswer) {
      return;
    }
    final onTranscript = _onTranscript;
    final onSpoken = _onSpoken;
    await useSpeechSettings(
      _apiClient.storage,
      otherSpeechLanguage(_appCode),
    );
    await cancelListening();
    // What was heard in the wrong language goes.
    onTranscript?.call('');
    await toggleListening(onTranscript: onTranscript, onSpoken: onSpoken);
  }

  Future<void> toggleListening({
    void Function(String transcript)? onTranscript,
    VoidCallback? onSpoken,
  }) async {
    if (_isListening) {
      await stopListening();
      return;
    }
    _onTranscript = onTranscript;
    _onSpoken = onSpoken;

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

    await _voiceService.startListening(
      localeId: listeningLocale(_appCode),
      onResult: (recognizedWords, finalResult) {
        if (_disposed || listenGen != _listenGeneration) {
          return;
        }
        _liveTranscript = recognizedWords;
        onTranscript?.call(recognizedWords);
        if (finalResult) {
          _listenGeneration++;
          _isListening = false;
        }
        _safeNotify();
        if (finalResult) {
          onSpoken?.call();
        }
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
    _answerLimit?.cancel();
    _isAwaitingAnswer = false;
    if (!_isListening) {
      return;
    }
    _isListening = false;
    await _voiceService.stopListening();
    _safeNotify();
  }

  Future<void> cancelListening() async {
    _listenGeneration++;
    _answerLimit?.cancel();
    _isAwaitingAnswer = false;
    _isListening = false;
    _liveTranscript = '';
    await _voiceService.cancelListening();
    _safeNotify();
  }

  Future<void> speakMessage(ChatMessageItem message) async {
    if (_interruptedMessageId == message.id) {
      // The touch has ended it already.
      _interruptedMessageId = null;
      return;
    }
    if (_speakingMessageId == message.id) {
      await stopSpeaking();
      return;
    }
    if (_isListening) {
      await stopListening();
    }
    await _say(message.id, sanitizeTextForSpeech(sentencesOfLines(message.content)));
  }

  /// Reads [text] aloud as a part of the message with [id]. [then] follows when
  /// it was heard to its end.
  Future<void> _say(String id, String text, {VoidCallback? then}) async {
    if (text.isEmpty) {
      return;
    }
    final generation = ++_speechGeneration;
    await _voiceService.stopSpeaking();
    if (_disposed || isOutOfSight || generation != _speechGeneration) {
      return;
    }
    _speakingMessageId = id;
    _safeNotify();

    await _voiceService.speak(
      text,
      languageCode: _preferredLanguageGetter?.call() ?? 'id',
      onComplete: () {
        if (!_disposed && generation == _speechGeneration) {
          _speakingMessageId = null;
          then?.call();
          _safeNotify();
        }
      },
    );
  }

  /// Reads a new reply aloud, and listens for the answer when it asks for an
  /// approval in a spoken conversation.
  void _speakReply(ChatMessageItem message, {required bool isSpoken}) {
    final pending = pendingActions(message);
    final asks = isSpoken && pending.isNotEmpty && pending.length <= 3;
    unawaited(
      _say(
        message.id,
        spokenReply(message, asks: asks),
        then: asks ? () => _listenForAnswer(message.id, pending) : null,
      ),
    );
  }

  /// Hears whether [asked] may be done.
  Future<void> _listenForAnswer(
    String messageId,
    List<InlineActionItem> asked, {
    bool isSecond = false,
  }) async {
    if (_disposed || isOutOfSight || _isStreaming || _isListening) {
      return;
    }
    final generation = ++_listenGeneration;
    bool isOver() => _disposed || generation != _listenGeneration;
    _isAwaitingAnswer = true;
    _liveTranscript = '';
    // The loudspeaker is silent for certain then.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (isOver() || !await _voiceService.initializeSpeech()) {
      if (!isOver()) {
        _endAnswer();
      }
      return;
    }
    if (isOver()) {
      return;
    }
    _isListening = true;
    _safeNotify();
    _answerLimit?.cancel();
    _answerLimit = Timer(const Duration(seconds: 12), () {
      if (!isOver()) {
        unawaited(cancelListening());
      }
    });
    await _voiceService.startListening(
      localeId: listeningLocale(_appCode),
      onResult: (words, isFinal) {
        if (isOver()) {
          return;
        }
        _liveTranscript = words;
        if (isFinal) {
          _endAnswer();
          unawaited(_answer(messageId, asked, words, isSecond: isSecond));
        } else {
          _safeNotify();
        }
      },
      // Silence. The buttons are still there.
      onError: (_) {
        if (!isOver()) {
          _endAnswer();
        }
      },
    );
  }

  /// A button has answered what the voice still asks or waits for.
  void _endQuestion() {
    if (_isAwaitingAnswer) {
      unawaited(cancelListening());
    }
    if (_speakingMessageId != null) {
      unawaited(stopSpeaking());
    }
  }

  void _endAnswer() {
    _listenGeneration++;
    _answerLimit?.cancel();
    _isAwaitingAnswer = false;
    _isListening = false;
    _safeNotify();
  }

  Future<void> _answer(
    String messageId,
    List<InlineActionItem> asked,
    String words, {
    required bool isSecond,
  }) async {
    final isStrict = asked.any(needsClearYes);
    final decision = readDecision(words, isStrict: isStrict);
    if (decision != SpokenDecision.unclear) {
      await _decide(messageId, asked, decision);
      return;
    }
    if (words.trim().isEmpty) {
      return;
    }
    await _say(
      messageId,
      isSecond
          ? tr(
              'I am still not sure, so nothing was done. Decide on the screen.',
              'Saya masih belum yakin, jadi belum ada yang dijalankan. '
                  'Putuskan di layar.',
            )
          : isStrict
          ? tr(
              'I am not sure. Say approve, or reject.',
              'Saya belum yakin. Ucapkan setuju, atau tolak.',
            )
          : tr(
              'I did not get that. Approve or reject?',
              'Saya kurang paham. Setuju atau tolak?',
            ),
      then: isSecond
          ? null
          : () => _listenForAnswer(messageId, asked, isSecond: true),
    );
  }

  /// Does with [asked] what was said, as far as it still waits.
  Future<void> _decide(
    String messageId,
    List<InlineActionItem> asked,
    SpokenDecision decision,
  ) async {
    List<InlineActionItem> now() {
      final ids = {for (final action in asked) action.proposalId};
      return [
        for (final message in _messages)
          for (final action in message.inlineActions)
            if (ids.contains(action.proposalId)) action,
      ];
    }

    final approves = decision == SpokenDecision.approve;
    for (final action in now()) {
      if (action.status != 'pending') {
        continue;
      }
      if (approves) {
        await approveInlineAction(action.proposalId);
      } else {
        await rejectInlineAction(action.proposalId);
      }
      if (_disposed || _errorMessage != null) {
        break;
      }
    }
    if (_disposed || !_isHeard) {
      return;
    }
    final isDone = now().every(
      (action) => action.status == (approves ? 'executed' : 'rejected'),
    );
    await _say(
      messageId,
      !isDone
          ? tr(
              'That did not work. Look at the screen.',
              'Belum berhasil. Lihat di layar.',
            )
          : approves
          ? tr('Done.', 'Selesai.')
          : tr('All right, I leave it.', 'Baik, tidak jadi.'),
    );
  }

  /// The actions of the last reply that [words] approve or reject.
  List<InlineActionItem> _decidedBy(String words) {
    final last = _messages.lastOrNull;
    final pending = last == null || last.role != 'assistant'
        ? const <InlineActionItem>[]
        : pendingActions(last);
    return pending.isEmpty ||
            readDecision(words, isStrict: pending.any(needsClearYes)) ==
                SpokenDecision.unclear
        ? const []
        : pending;
  }

  /// Whether [words] approve what the last reply has done already, so that the
  /// assistant would look for something else to do.
  bool _approvesNothing(String words) {
    final last = _messages.lastOrNull;
    return last != null &&
        last.role == 'assistant' &&
        !last.content.contains('?') &&
        pendingActions(last).isEmpty &&
        last.inlineActions.any((action) => action.status == 'executed') &&
        readDecision(words, isStrict: false) == SpokenDecision.approve;
  }

  /// Whether [words] belong to the last reply and are not a new request.
  bool isAnswer(String words) =>
      _decidedBy(words).isNotEmpty || _approvesNothing(words);

  bool get _isHeard => switch (speechSettings.value.replies) {
    SpokenReplies.whenSpoken => _isSpokenTurn,
    SpokenReplies.always => true,
    SpokenReplies.never => false,
  };

  /// Ends the voice after a touch of the screen. A button that was touched may
  /// want the same.
  void interruptSpeech() {
    final id = _speakingMessageId;
    if (id == null) {
      return;
    }
    _interruptedMessageId = id;
    _interruption?.cancel();
    _interruption = Timer(const Duration(milliseconds: 400), () {
      _interruptedMessageId = null;
    });
    unawaited(stopSpeaking());
  }

  /// Nobody listens any more, so a reply on its way stays silent.
  Future<void> endSpokenTurn() async {
    _isSpokenTurn = false;
    await stopVoiceInteraction();
  }

  Future<void> stopSpeaking() async {
    _speechGeneration++;
    _speakingMessageId = null;
    await _voiceService.stopSpeaking();
    _safeNotify();
  }

  Future<void> stopVoiceInteraction() async {
    if (_isListening || _isAwaitingAnswer) {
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

  /// The conversations with [words] in their title or messages.
  Future<List<ConversationSummary>> searchConversations(String words) async {
    final found = await _apiClient.getJson(
      '/api/v1/conversations',
      queryParameters: {'q': words},
    );
    return found is Map && found['items'] is List
        ? _parseConversations(found['items'] as List)
        : const [];
  }

  Future<void> renameConversation(String id, String title) async {
    try {
      final answer = await _apiClient.patchJson(
        '/api/v1/conversations/$id',
        body: {'title': title},
      );
      final renamed = ConversationSummary.fromJson(
        answer as Map<String, dynamic>,
      );
      _conversations = [
        for (final item in _conversations) item.id == id ? renamed : item,
      ];
      if (_activeConversation?.id == id) {
        _activeConversation = renamed;
      }
    } on ApiException catch (error) {
      _errorCode = error.code;
      _errorMessage = error.message;
    }
    _safeNotify();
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

  /// Whether [message] is the last one of the user and nothing was done or
  /// proposed after it, so that another one can take its place.
  bool canReplace(ChatMessageItem message) {
    final index = _messages.lastIndexWhere((item) => item.role == 'user');
    return !isReplying &&
        index >= 0 &&
        _messages[index].id == message.id &&
        _messages.skip(index).every((item) => item.inlineActions.isEmpty);
  }

  /// Whether [reply] can be made once more.
  bool canRetry(ChatMessageItem reply) =>
      reply.role == 'assistant' &&
      _messages.length > 1 &&
      _messages.last.id == reply.id &&
      canReplace(_messages[_messages.length - 2]);

  /// Asks for another reply to the last message.
  Future<bool> retry() async {
    final message = _messages.lastWhere((item) => item.role == 'user');
    return sendMessage(message.words, replaces: message, isRetry: true);
  }

  /// Sends [text] with the attached photos, in place of [replaces] when that
  /// can be replaced. [isSpoken] when the user said it,
  /// which can also answer an approval. False when it was not sent; a message
  /// that was stopped is dealt with by [stopReply].
  Future<bool> sendMessage(
    String text, {
    bool isSpoken = false,
    ChatMessageItem? replaces,
    bool isRetry = false,
  }) async {
    final trimmed = text.trim();
    final old = replaces != null && canReplace(replaces) ? replaces : null;
    // Attached photos wait for a message of their own while a reply is retried.
    final photos = isRetry ? const <PickedVisionImage>[] : _attached;
    if (trimmed.isEmpty && photos.isEmpty && !(old?.hasPhoto ?? false) ||
        isReplying) {
      return false;
    }

    await stopVoiceInteraction();
    _isSpokenTurn = isSpoken;
    final isPlain = photos.isEmpty && old == null;
    if (isPlain && isSpoken && _isHeard && _approvesNothing(trimmed)) {
      unawaited(
        _say(
          _messages.last.id,
          tr(
            'That is done already. Nothing waits for you.',
            'Itu sudah dijalankan. Tidak ada yang menunggu persetujuan.',
          ),
        ),
      );
      return true;
    }
    final decided = isPlain
        ? _decidedBy(trimmed)
        : const <InlineActionItem>[];
    if (decided.isNotEmpty) {
      await _decide(
        _messages.last.id,
        decided,
        readDecision(trimmed, isStrict: decided.any(needsClearYes)),
      );
      return true;
    }
    // The settings may have changed in the app while the panel was ready.
    unawaited(loadSpeechSettings(_apiClient.storage));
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
    var userMsgId = _newMessageId();
    final turn = ++_turn;
    _turnMessageId = userMsgId;
    var assistantMsgId = 'local-assistant-${++_tempIdCounter}';
    final imageIds = photos.isEmpty
        ? old?.imageIds ?? const <String>[]
        : [for (final _ in photos) 'local-photo-${++_tempIdCounter}'];
    for (final (index, photo) in photos.indexed) {
      _keepPhoto(imageIds[index], photo.bytes);
    }
    final hasPhoto = imageIds.isNotEmpty || (old?.hasPhoto ?? false);
    _sent = photos;
    _isRetry = isRetry;
    if (!isRetry) {
      _attached = const [];
    }
    _replaced = old == null
        ? const []
        : _messages.sublist(_messages.indexWhere((item) => item.id == old.id));

    final userMessage = ChatMessageItem(
      id: userMsgId,
      conversationId: convId,
      role: 'user',
      content: hasPhoto ? '[Foto] $trimmed'.trim() : trimmed,
      metadata: hasPhoto ? {'photo': true, 'images': imageIds} : null,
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
      ..._messages.take(_messages.length - _replaced.length),
      userMessage,
      assistantPlaceholder,
    ];
    _isStreaming = true;
    _safeNotify();

    void updateAssistant(
      ChatMessageItem Function(ChatMessageItem current) transform,
    ) {
      _messages = _messages
          .map((msg) => msg.id == assistantMsgId ? transform(msg) : msg)
          .toList();
    }

    void rollbackOrFinalizeFailedTurn() {
      final reply = _messages
          .where((msg) => msg.id == assistantMsgId)
          .firstOrNull;
      // The server forgets a message that nothing came of.
      if (reply == null ||
          reply.inlineActions.isEmpty && reply.content.isEmpty) {
        _messages = [
          for (final msg in _messages)
            if (msg.id != userMsgId && msg.id != assistantMsgId) msg,
          ..._replaced,
        ];
        if (_attached.isEmpty) {
          _attached = photos;
        }
      } else {
        updateAssistant((msg) => msg.copyWith(isStreaming: false));
      }
    }

    try {
      final events = _apiClient.streamChatMessage(
        convId,
        trimmed,
        messageId: userMsgId,
        images: [
          for (final photo in photos)
            {
              'image_base64': base64Encode(photo.bytes),
              'mime_type': inferVisionMimeType(photo.bytes)!,
            },
        ],
        replaces: old?.id,
      );
      await for (final event in events) {
        if (turn != _turn) {
          return true;
        }
        switch (event.event) {
          case 'message_start':
            final serverUserId = event.data['user_message_id']?.toString();
            final serverAssistantId =
                event.data['assistant_message_id']?.toString();
            if (event.data['image_ids'] case final List ids
                when ids.length == imageIds.length && ids.isNotEmpty) {
              for (final (index, id) in ids.indexed) {
                if (_photos[imageIds[index]] case final bytes?) {
                  _keepPhoto('$id', bytes);
                }
              }
              _messages = [
                for (final msg in _messages)
                  msg.id == userMsgId
                      ? msg.copyWith(metadata: {'photo': true, 'images': ids})
                      : msg,
              ];
            }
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
              updateAssistant(
                (msg) => msg.copyWith(content: '${msg.content}$delta'),
              );
              _safeNotify();
            }

          case 'action_executed':
            final proposalId = (event.data['proposal_id'] ?? '').toString();
            final actionType = (event.data['action_type'] ?? '').toString();
            final summary = (event.data['summary'] ?? '').toString();
            final rawPayload = event.data['payload'];
            final payload = rawPayload is Map
                ? rawPayload.map((k, v) => MapEntry(k.toString(), v))
                : <String, dynamic>{};
            final item = InlineActionItem(
              proposalId: proposalId,
              actionType: actionType,
              summary: _titleOf(actionType, payload, summary),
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
            final proposalId = (event.data['proposal_id'] ?? '').toString();
            final actionType = (event.data['action_type'] ?? '').toString();
            final riskLevel = (event.data['risk_level'] ?? '3').toString();
            final summary = (event.data['summary'] ?? '').toString();
            final rawPayload = event.data['payload'];
            final payload = rawPayload is Map
                ? rawPayload.map((k, v) => MapEntry(k.toString(), v))
                : <String, dynamic>{};
            final item = InlineActionItem(
              proposalId: proposalId,
              actionType: actionType,
              summary: _titleOf(actionType, payload, summary),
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

      if (turn != _turn) {
        return true;
      }
      updateAssistant((msg) => msg.copyWith(isStreaming: false));
      _isStreaming = false;
      _safeNotify();
      if (_isHeard && !isOutOfSight) {
        final finalAssistant = _messages.cast<ChatMessageItem?>().firstWhere(
          (msg) => msg != null && msg.id == assistantMsgId,
          orElse: () => null,
        );
        if (finalAssistant != null) {
          _speakReply(finalAssistant, isSpoken: _isSpokenTurn);
        }
      }
      return true;
    } catch (e) {
      if (turn != _turn) {
        return true;
      }
      _errorCode = e is ApiException ? e.code : 'STREAM_ERROR';
      _errorMessage = e is ApiException ? e.message : e.toString();
      _isStreaming = false;
      rollbackOrFinalizeFailedTurn();
      _safeNotify();
      return false;
    } finally {
      _catchUp();
    }
  }

  /// Stops the reply that is on its way. Returns the words of the message, to
  /// be sent another way, or null when it stays because something was done.
  String? stopReply() {
    final conversation = _activeConversation?.id;
    final message = _messages
        .where((message) => message.id == _turnMessageId)
        .firstOrNull;
    if (!isReplying || conversation == null || message == null) {
      return null;
    }
    _turn++;
    _isStreaming = false;
    _isSpokenTurn = false;
    final wasPhoto = _isAnalyzingImage;
    _isAnalyzingImage = false;
    final reply = _messages.last;
    final isGone =
        reply.inlineActions.isEmpty && (wasPhoto || reply.content.isEmpty);
    if (isGone) {
      _messages = [
        for (final item in _messages)
          if (item.id != message.id && item.id != reply.id) item,
        ..._replaced,
      ];
      if (_attached.isEmpty) {
        _attached = _sent;
      }
    } else {
      _messages = [
        for (final item in _messages)
          item.id == reply.id ? item.copyWith(isStreaming: false) : item,
      ];
    }
    _safeNotify();
    unawaited(_stopOnServer(conversation, message.id, isGone: isGone));
    return isGone && !_isRetry ? message.words : null;
  }

  Future<void> _stopOnServer(
    String conversationId,
    String messageId, {
    required bool isGone,
  }) async {
    for (var attempt = 0; attempt < 4 && !_disposed; attempt++) {
      try {
        final answer = await _apiClient.postJson(
          '/api/v1/conversations/$conversationId/messages/$messageId/stop',
        );
        final isGoneThere = answer is Map && answer['removed'] == true;
        if (!_disposed && (isGoneThere != isGone || !isGone)) {
          // The server knows what was done before it stopped.
          await refresh();
          _onWorkspaceMutated?.call();
        }
        return;
      } on ApiException catch (error) {
        if (error.statusCode != 404) {
          return;
        }
        // The message may still be on its way there.
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  void removePhoto(PickedVisionImage photo) {
    _attached = [
      for (final item in _attached)
        if (!identical(item, photo)) item,
    ];
    _safeNotify();
  }

  String? _draft;

  /// Puts [words] and [photos] where the next message is written. Nothing is
  /// sent.
  void fillComposer(
    String words, {
    List<PickedVisionImage> photos = const [],
  }) {
    _draft = words;
    final usable = [
      for (final photo in photos)
        if (_isUsable(photo)) photo,
    ];
    _attached = [..._attached, ...usable.take(kMostPhotos - _attached.length)];
    _safeNotify();
  }

  /// The words of [fillComposer], once.
  String? takeDraft() {
    final draft = _draft;
    _draft = null;
    return draft;
  }

  /// Lets the user pick photos, which join those of the next message.
  Future<bool> attachPhotos(VisionImageSource source) async {
    final room = kMostPhotos - _attached.length;
    if (room <= 0) {
      return false;
    }
    final picked = await _pick(source, limit: room);
    _attached = [..._attached, ...picked];
    _safeNotify();
    return picked.isNotEmpty;
  }

  /// Lets the user pick a receipt, which is read at once.
  Future<bool> scanReceipt(VisionImageSource source) async {
    final picked = await _pick(source, limit: 1);
    return picked.isNotEmpty &&
        await _sendPhoto(picked.single, '', mode: 'receipt');
  }

  /// The picked photos that can be sent. The error tells of another one.
  Future<List<PickedVisionImage>> _pick(
    VisionImageSource source, {
    required int limit,
  }) async {
    if (isReplying || _isPickingImage) {
      return const [];
    }
    _isPickingImage = true;
    try {
      await stopVoiceInteraction();
      final picked = source == VisionImageSource.camera
          ? [?await _visionPicker.pickImage(source)]
          : await _visionPicker.pickImages(limit: limit);
      if (picked.isNotEmpty) {
        _errorCode = null;
        _errorMessage = null;
      }
      return [
        for (final photo in picked)
          if (_isUsable(photo)) photo,
      ];
    } catch (e) {
      _errorCode = 'IMAGE_PICK_ERROR';
      _errorMessage = e.toString();
      return const [];
    } finally {
      _isPickingImage = false;
      _safeNotify();
    }
  }

  bool _isUsable(PickedVisionImage photo) {
    final error = photo.bytes.isEmpty
        ? (
            'EMPTY_IMAGE',
            tr('Selected image is empty.', 'Gambar yang dipilih kosong.'),
          )
        : photo.bytes.length > kMaxVisionImageBytes
        ? (
            'IMAGE_TOO_LARGE',
            tr('Image exceeds the 5 MB limit.', 'Gambar lebih besar dari 5 MB.'),
          )
        : inferVisionMimeType(photo.bytes) == null
        ? (
            'UNSUPPORTED_IMAGE_FORMAT',
            tr(
              'Only JPEG, PNG, and WEBP images are supported.',
              'Hanya gambar JPEG, PNG, dan WEBP yang didukung.',
            ),
          )
        : null;
    if (error == null) {
      return true;
    }
    _errorCode = error.$1;
    _errorMessage = error.$2;
    return false;
  }

  Future<bool> _sendPhoto(
    PickedVisionImage photo,
    String prompt, {
    String mode = 'auto',
  }) async {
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
    final now = DateTime.now().toUtc();
    final userMsgId = _newMessageId();
    final turn = ++_turn;
    _turnMessageId = userMsgId;
    _replaced = const [];
    _isRetry = false;
    _sent = [photo];
    final imageId = 'local-photo-${++_tempIdCounter}';
    _keepPhoto(imageId, photo.bytes);
    final assistantMsgId = 'local-vision-assistant-${++_tempIdCounter}';

    final userMessage = ChatMessageItem(
      id: userMsgId,
      conversationId: convId,
      role: 'user',
      content: '[Foto] $prompt'.trim(),
      metadata: {
        'photo': true,
        'images': [imageId],
      },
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
          'image_base64': base64Encode(photo.bytes),
          'mime_type': inferVisionMimeType(photo.bytes),
          'mode': mode,
          if (prompt.isNotEmpty) 'prompt': prompt,
          'conversation_id': convId,
          'message_id': userMsgId,
          'create_proposals': true,
        },
        timeout: _apiClient.startupTimeout,
      );
      if (turn != _turn) {
        return true;
      }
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
                    id: decoded['assistant_message_id']?.toString(),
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
      if (_isHeard && !isOutOfSight) {
        _speakReply(_messages.last, isSpoken: _isSpokenTurn);
      }
      return true;
    } catch (e) {
      if (turn != _turn) {
        return true;
      }
      _errorCode = e is ApiException ? e.code : 'VISION_ANALYZE_ERROR';
      _errorMessage = e is ApiException ? e.message : e.toString();
      rollbackPlaceholder();
      if (_attached.isEmpty) {
        _attached = [photo];
      }
      return false;
    } finally {
      if (turn == _turn) {
        _isAnalyzingImage = false;
        _safeNotify();
      }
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

  /// For what an approval card offers to choose from.
  FinanceController newFinanceController() =>
      FinanceController(apiClient: _apiClient);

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
    _endQuestion();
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
          payload: decoded is Map<String, dynamic> && decoded['payload'] is Map
              ? Map<String, dynamic>.from(decoded['payload'] as Map)
              : null,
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
    _endQuestion();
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
