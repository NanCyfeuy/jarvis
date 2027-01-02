import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../core/utils/action_labels.dart';
import '../../core/utils/action_titles.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../core/voice/speech_settings.dart';
import '../../shared/widgets/action_cards.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/markdown_message_text.dart';
import '../../shared/widgets/speech_language_chip.dart';
import '../../shared/widgets/speech_stopper.dart';
import '../finance/finance_controller.dart';
import 'chat_controller.dart';
import 'chat_photos.dart';
import 'conversation_sheet.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.controller,
    this.onOpenAiSettings,
    this.onEditCreated,
    this.onOpenSpeech,
  });

  final ChatController controller;
  final VoidCallback? onOpenAiSettings;

  /// Opens how replies are read aloud.
  final VoidCallback? onOpenSpeech;

  /// Opens what an executed action created; without it there is no Edit button.
  final Future<void> Function(String proposalId, CreatedItem item)?
  onEditCreated;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _lastScrollSignature = '';
  String? _lastMessageId;
  bool _scrollScheduled = false;
  bool _pendingAnimate = false;

  /// Whether what stands in the field was spoken.
  bool _isDictated = false;
  late final AppLifecycleListener _lifecycle;

  /// The message whose words stand in the field to be changed.
  ChatMessageItem? _edited;
  late final _inputFocus = FocusNode(onKeyEvent: _onInputKey);

  /// Whether the newest message is out of sight.
  final _isAway = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    // Nothing speaks or listens behind another app.
    _lifecycle = AppLifecycleListener(
      onHide: () {
        widget.controller.isOutOfSight = true;
        widget.controller.endSpokenTurn();
      },
      onShow: () => widget.controller.isOutOfSight = false,
    );
    _scrollController.addListener(
      () => _isAway.value = _scrollController.offset > 240,
    );
    _lastScrollSignature = _computeScrollSignature();
    _lastMessageId = widget.controller.messages.lastOrNull?.id;
    widget.controller.addListener(_handleControllerChanged);
    _takeDraft();
    if (!widget.controller.hasLoadedConversations &&
        !widget.controller.isLoadingConversations) {
      widget.controller.loadConversations();
    } else if (widget.controller.messages.isNotEmpty) {
      _scheduleScrollToBottom(animate: false);
    }
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _lastScrollSignature = _computeScrollSignature();
      _lastMessageId = widget.controller.messages.lastOrNull?.id;
      if (!widget.controller.hasLoadedConversations &&
          !widget.controller.isLoadingConversations) {
        widget.controller.loadConversations();
      } else if (widget.controller.messages.isNotEmpty) {
        _scheduleScrollToBottom(animate: false);
      }
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.controller.removeListener(_handleControllerChanged);
    _inputController.dispose();
    _inputFocus.dispose();
    _isAway.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _computeScrollSignature() {
    final messages = widget.controller.messages;
    if (messages.isEmpty) {
      return 'empty:${widget.controller.isStreaming}:${widget.controller.isAnalyzingImage}';
    }
    // Only the newest message counts, so loading earlier ones does not scroll.
    final last = messages.last;
    return '${last.id}:${last.content.length}:'
        '${last.inlineActions.length}:${last.toolStatuses.length}:'
        '${widget.controller.isStreaming}:${widget.controller.isAnalyzingImage}';
  }

  /// Puts what was shared with the app behind what is typed.
  void _takeDraft() {
    final draft = widget.controller.takeDraft();
    if (draft == null || draft.isEmpty) {
      return;
    }
    // Shared words are a new message, not a change of an old one.
    if (_edited != null) {
      _edited = null;
      _inputController.clear();
    }
    final typed = _inputController.text;
    final text = typed.isEmpty ? draft : '$typed\n$draft';
    _inputController.text = text;
    _inputController.selection = TextSelection.collapsed(offset: text.length);
  }

  void _handleControllerChanged() {
    _takeDraft();
    final signature = _computeScrollSignature();
    if (signature == _lastScrollSignature) {
      return;
    }
    _lastScrollSignature = signature;
    final previousId = _lastMessageId;
    final messages = widget.controller.messages;
    _lastMessageId = messages.lastOrNull?.id;

    if (messages.isEmpty) {
      return;
    }

    // Animate only when a message was added to the conversation on screen.
    final shouldAnimate =
        !widget.controller.isStreaming &&
        previousId != _lastMessageId &&
        messages.any((m) => m.id == previousId);
    _scheduleScrollToBottom(animate: shouldAnimate);
  }

  void _scheduleScrollToBottom({required bool animate}) {
    if (_scrollScheduled) {
      _pendingAnimate = _pendingAnimate && animate;
      return;
    }
    _pendingAnimate = animate;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      final useAnimation = _pendingAnimate;
      _pendingAnimate = false;
      _scrollToBottom(animate: useAnimation, settlePass: true);
    });
  }

  void _scrollToBottom({required bool animate, required bool settlePass}) {
    if (!mounted || !_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    // The list is reversed, so the newest message is at the minimum extent.
    final target = position.minScrollExtent;
    if ((target - position.pixels).abs() < 1.0) {
      return;
    }
    if (animate) {
      _scrollController
          .animateTo(
            target,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          )
          .then((_) {
            if (settlePass) {
              _scrollToBottom(animate: false, settlePass: false);
            }
          });
      return;
    }
    _scrollController.jumpTo(target);
    if (settlePass) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToBottom(animate: false, settlePass: false);
      });
    }
  }

  /// Enter of a physical keyboard sends, and with Shift it makes a line. Keys
  /// that a keyboard on the screen sends have no physical key of their own.
  KeyEventResult _onInputKey(FocusNode node, KeyEvent event) {
    final isEnter =
        event.physicalKey == PhysicalKeyboardKey.enter ||
        event.physicalKey == PhysicalKeyboardKey.numpadEnter;
    final keys = HardwareKeyboard.instance;
    if (!isEnter ||
        keys.isShiftPressed ||
        keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        _inputController.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      unawaited(_sendMessage());
    }
    return KeyEventResult.handled;
  }

  Future<void> _sendMessage() async {
    final controller = widget.controller;
    if (controller.isReplying || controller.isLoadingMessages) {
      return;
    }
    if (controller.isListening) {
      await controller.stopListening();
    }
    final text = _inputController.text;
    final edited = _edited;
    if (text.trim().isEmpty &&
        controller.attachedPhotos.isEmpty &&
        !(edited?.hasPhoto ?? false)) {
      return;
    }
    final isSpoken = _isDictated;
    _inputController.clear();
    _isDictated = false;
    if (edited != null) {
      setState(() => _edited = null);
    }
    final ok = await controller.sendMessage(
      text,
      isSpoken: isSpoken,
      replaces: edited,
    );
    if (!ok && mounted) {
      _giveBack(text);
    }
  }

  /// Puts words that were not sent into the field again.
  void _giveBack(String text) {
    if (_inputController.text.isEmpty) {
      _inputController.text = text;
      _inputController.selection = TextSelection.collapsed(offset: text.length);
    }
  }

  void _stopReply() {
    if (widget.controller.stopReply() case final text?) {
      _giveBack(text);
    }
  }

  Future<void> _addPhoto() async {
    final source = await showModalBottomSheet<VisionImageSource>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          key: const Key('vision_capture_sheet'),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppRow(
                key: const Key('vision_take_photo_btn'),
                leading: const Icon(LucideIcons.camera, size: 22),
                title: tr('Take a photo', 'Ambil foto'),
                onTap: () => Navigator.pop(context, VisionImageSource.camera),
              ),
              AppRow(
                key: const Key('vision_gallery_btn'),
                leading: const Icon(LucideIcons.images, size: 22),
                title: tr('Choose from the gallery', 'Pilih dari galeri'),
                onTap: () => Navigator.pop(context, VisionImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
    if (source != null && mounted) {
      await widget.controller.attachPhotos(source);
    }
  }

  void _edit(ChatMessageItem message) {
    setState(() => _edited = message);
    _isDictated = false;
    _inputController.text = message.words;
    _inputController.selection = TextSelection.collapsed(
      offset: message.words.length,
    );
    _inputFocus.requestFocus();
  }

  void _stopEditing() {
    setState(() => _edited = null);
    _inputController.clear();
  }

  Future<void> _showMessageMenu(ChatMessageItem message) async {
    final act = await showModalBottomSheet<VoidCallback>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.words.isNotEmpty)
                AppRow(
                  key: const Key('chat_copy_message'),
                  leading: const Icon(LucideIcons.copy, size: 22),
                  title: tr('Copy', 'Salin'),
                  onTap: () => Navigator.pop(
                    context,
                    () => Clipboard.setData(
                      ClipboardData(text: message.words),
                    ),
                  ),
                ),
              if (!widget.controller.isReplying)
                AppRow(
                  key: const Key('chat_edit_message'),
                  leading: const Icon(LucideIcons.pencil, size: 22),
                  title: tr('Edit and send again', 'Edit dan kirim lagi'),
                  onTap: () => Navigator.pop(context, () => _edit(message)),
                ),
            ],
          ),
        ),
      ),
    );
    if (mounted) {
      act?.call();
    }
  }

  /// What is said is sent as soon as the user stops speaking.
  Future<void> _toggleVoiceInput() async {
    await widget.controller.toggleListening(
      onTranscript: (words) {
        if (!mounted) {
          return;
        }
        _isDictated = words.isNotEmpty;
        _inputController.text = words;
        _inputController.selection = TextSelection.collapsed(
          offset: words.length,
        );
      },
      onSpoken: () {
        if (mounted && _isDictated) {
          _sendMessage();
        }
      },
    );
  }

  Future<void> _cancelVoiceInput() async {
    await widget.controller.cancelListening();
    if (mounted && _isDictated) {
      _inputController.clear();
      _isDictated = false;
    }
  }


  Widget _buildComposer(
    BuildContext context, {
    required bool isBusy,
    required int maxLines,
  }) {
    final controller = widget.controller;
    final photos = controller.attachedPhotos;
    final hasPhoto = photos.isNotEmpty || (_edited?.hasPhoto ?? false);
    final micButton = IconButton(
      key: const Key('chat_photo_mic_button'),
      tooltip: tr('Speak a message', 'Ucapkan pesan'),
      onPressed: isBusy ? null : _toggleVoiceInput,
      icon: const Icon(LucideIcons.mic, size: 22),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Material(
        color: context.jarvis.bgSurface,
        borderRadius: BorderRadius.circular(26),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_edited != null)
                Padding(
                  padding: const EdgeInsets.only(left: 16, right: 2),
                  child: Row(
                    children: [
                      const Icon(LucideIcons.pencil, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr('Editing a message', 'Mengedit pesan'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      IconButton(
                        key: const Key('chat_stop_editing'),
                        tooltip: tr('Stop editing', 'Batal mengedit'),
                        onPressed: _stopEditing,
                        icon: const Icon(LucideIcons.x, size: 18),
                      ),
                    ],
                  ),
                ),
              if (photos.isNotEmpty)
                AttachedPhotos(photos: photos, onRemove: controller.removePhoto),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    key: const Key('chat_camera_button'),
                    tooltip: tr('Add a photo', 'Tambah foto'),
                    onPressed: isBusy || photos.length >= kMostPhotos
                        ? null
                        : _addPhoto,
                    icon: const Icon(LucideIcons.image, size: 22),
                  ),
                  Expanded(
                    child: TextField(
                      key: const Key('chat_input_field'),
                      controller: _inputController,
                      focusNode: _inputFocus,
                      minLines: 1,
                      maxLines: maxLines,
                      // Enter of the keyboard makes a line; the button sends.
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (text) {
                        if (text.trim().isEmpty) {
                          _isDictated = false;
                        }
                      },
                      decoration: InputDecoration(
                        hintText: !hasPhoto
                            ? tr('Message $assistantName...', 'Tulis pesan')
                            : tr('Ask about the photo', 'Tanya soal foto ini'),
                        hintMaxLines: 1,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 12,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  // The microphone gives way to the send button once there is
                  // something to send, and that to the one that stops a reply.
                  ListenableBuilder(
                    listenable: _inputController,
                    builder: (context, _) {
                      final isEmpty = _inputController.text.trim().isEmpty;
                      if (controller.isReplying) {
                        return _RoundButton(
                          key: const Key('chat_stop_button'),
                          icon: LucideIcons.square,
                          label: tr('Cancel the message', 'Batalkan pesan'),
                          onPressed: _stopReply,
                        );
                      }
                      if (isEmpty &&
                          (controller.isListening || !hasPhoto)) {
                        return _RoundButton(
                          key: const Key('chat_mic_button'),
                          icon: controller.isListening
                              ? LucideIcons.square
                              : LucideIcons.mic,
                          label: controller.isListening
                              ? tr('Stop listening', 'Berhenti mendengarkan')
                              : tr('Speak a message', 'Ucapkan pesan'),
                          onPressed: isBusy ? null : _toggleVoiceInput,
                        );
                      }
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isEmpty) micButton,
                          _RoundButton(
                            key: const Key('chat_send_button'),
                            icon: LucideIcons.arrowUp,
                            label: tr('Send message', 'Kirim pesan'),
                            onPressed: isBusy || controller.isLoadingMessages
                                ? null
                                : _sendMessage,
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final activeTitle = conversationTitle(widget.controller.activeConversation);
        final messages = widget.controller.messages;
        final errorMessage = widget.controller.errorMessage;
        final errorCode = widget.controller.errorCode;
        final isListening = widget.controller.isListening;
        final isAnalyzingImage = widget.controller.isAnalyzingImage;
        final isComposerBusy = widget.controller.isStreaming || isAnalyzingImage;
        final voiceErrorMessage = widget.controller.voiceErrorMessage;
        final replies = speechSettings.value.replies;
        final speakingMessageId = widget.controller.speakingMessageId;

        return Material(
          color: tokens.bgCanvas,
          child: SafeArea(
            bottom: false,
            child: SpeechStopper(
            onTap: widget.controller.interruptSpeech,
            child: LayoutBuilder(
            builder: (context, constraints) {
            // The banners share a limited height and scroll inside it, so that
            // the message field stays on screen.
            final bannerCount = [
              errorMessage != null,
              isListening,
              voiceErrorMessage != null,
            ].where((shown) => shown).length;
            final bannerHeight = bannerCount == 0
                ? 0.0
                : constraints.maxHeight * 0.25 / bannerCount;
            // A short screen leaves the message field fewer lines.
            final inputLines = constraints.maxHeight < 500 ? 2 : 4;
            return Column(
            children: [
              PageTitle(
                assistantName,
                subtitle: activeTitle,
                actions: [
                  IconButton(
                    key: const Key('chat_auto_read_button'),
                    onPressed: widget.onOpenSpeech,
                    tooltip: tr(
                      'Read replies aloud: ${replies.label}',
                      'Jawaban dibacakan: ${replies.label}',
                    ),
                    color: replies == SpokenReplies.always
                        ? tokens.brandAccent
                        : null,
                    icon: Icon(
                      replies == SpokenReplies.never
                          ? LucideIcons.volumeX
                          : LucideIcons.volume2,
                      size: 22,
                    ),
                  ),
                  IconButton(
                    key: const Key('chat_new_button'),
                    onPressed: widget.controller.isStreaming
                        ? null
                        : () => widget.controller.createNewConversation(),
                    tooltip: tr('New conversation', 'Percakapan baru'),
                    icon: const Icon(LucideIcons.squarePen, size: 22),
                  ),
                  IconButton(
                    key: const Key('chat_drawer_button'),
                    onPressed: () =>
                        showConversationSheet(context, widget.controller),
                    tooltip: tr('Conversations', 'Percakapan'),
                    icon: const Icon(LucideIcons.history, size: 22),
                  ),
                ],
              ),
              Expanded(
                child: widget.controller.isLoadingMessages && messages.isEmpty
                    ? Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: tokens.brandAccent,
                        ),
                      )
                    : messages.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const IconBubble(
                                LucideIcons.messageCircle,
                                JarvisHue.blue,
                                size: 48,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                tr('Ask $assistantName anything', 'Tanya apa saja ke $assistantName'),
                                style: textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                tr('Create tasks, schedule reminders, or review proposed actions inline.', 'Catat tugas, pasang pengingat, atau minta ringkasan dengan kata-kata Anda sendiri.'),
                                textAlign: TextAlign.center,
                                style: textTheme.bodySmall,
                              ),
                              const SizedBox(height: 16),
                              for (final (index, words) in _suggestions.indexed)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: OutlinedButton(
                                      key: Key('chat_suggestion_$index'),
                                      onPressed: isComposerBusy
                                          ? null
                                          : () => widget.controller.sendMessage(
                                              words,
                                            ),
                                      child: Text(
                                        words,
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      )
                    : Stack(
                        children: [
                        Align(
                        alignment: Alignment.topCenter,
                        child: ListView.separated(
                          controller: _scrollController,
                          reverse: true,
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(
                            JarvisSpacing.screenHorizontal,
                            14,
                            JarvisSpacing.screenHorizontal,
                            16,
                          ),
                          itemCount:
                              messages.length +
                              (widget.controller.hasMoreMessages ? 1 : 0),
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: JarvisSpacing.sectionGap),
                          itemBuilder: (context, index) {
                            if (index == messages.length) {
                              return _LoadMoreButton(
                                buttonKey: const Key('chat_load_older'),
                                label: tr('Load earlier messages', 'Muat pesan sebelumnya'),
                                isLoading: widget.controller.isLoadingOlder,
                                errorMessage:
                                    widget.controller.olderMessagesError,
                                onPressed: widget.controller.loadOlderMessages,
                              );
                            }
                            final message =
                                messages[messages.length - 1 - index];
                            if (message.role == 'user') {
                              return _UserMessageBubble(
                                message: message,
                                controller: widget.controller,
                                onLongPress: () => _showMessageMenu(message),
                              );
                            }
                            return AssistantMessageBlock(
                              message: message,
                              busyProposalIds:
                                  widget.controller.busyProposalIds,
                              isSpeaking: speakingMessageId == message.id,
                              onToggleSpeak: () =>
                                  widget.controller.speakMessage(message),
                              onApprove: (id) =>
                                  widget.controller.approveInlineAction(id),
                              onEditApprove: (id, overridePayload) =>
                                  widget.controller.approveInlineAction(
                                    id,
                                    payloadOverride: overridePayload,
                                  ),
                              onReject: (id) =>
                                  widget.controller.rejectInlineAction(id),
                              onUndo: (id) =>
                                  widget.controller.undoInlineAction(id),
                              onEditCreated: widget.onEditCreated,
                              newFinance:
                                  widget.controller.newFinanceController,
                              onRetry: widget.controller.canRetry(message)
                                  ? widget.controller.retry
                                  : null,
                            );
                          },
                        ),
                      ),
                          Positioned(
                            right: 16,
                            bottom: 8,
                            child: ValueListenableBuilder(
                              valueListenable: _isAway,
                              builder: (_, isAway, _) => isAway
                                  ? IconButton.filledTonal(
                                      key: const Key('chat_to_newest'),
                                      tooltip: tr(
                                        'To the newest message',
                                        'Ke pesan terbaru',
                                      ),
                                      onPressed: () =>
                                          _scrollController.animateTo(
                                            0,
                                            duration: const Duration(
                                              milliseconds: 250,
                                            ),
                                            curve: Curves.easeOut,
                                          ),
                                      icon: const Icon(
                                        LucideIcons.arrowDown,
                                        size: 20,
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                        ],
                      ),
              ),
              if (errorMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    JarvisSpacing.screenHorizontal,
                    4,
                    JarvisSpacing.screenHorizontal,
                    4,
                  ),
                  child: Container(
                    key: const Key('chat_error_banner'),
                    width: double.infinity,
                    constraints: BoxConstraints(maxHeight: bannerHeight),
                    decoration: BoxDecoration(
                      color: tokens.semanticDangerSurface,
                      borderRadius: BorderRadius.circular(JarvisRadii.banner),
                      border: Border.all(color: tokens.semanticDangerBorder),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              LucideIcons.circleAlert,
                              size: 18,
                              color: tokens.semanticDanger,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                errorMessage,
                                style: textTheme.bodySmall?.copyWith(
                                  color: tokens.semanticDanger,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (errorCode == 'LLM_NOT_CONFIGURED' &&
                            widget.onOpenAiSettings != null) ...[
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            key: const Key('chat_open_ai_settings_button'),
                            onPressed: widget.onOpenAiSettings,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: tokens.brandAccent,
                              backgroundColor: tokens.bgSurface,
                              side: BorderSide(color: tokens.borderStrong),
                              minimumSize: const Size(0, 44),
                            ),
                            icon: const Icon(LucideIcons.slidersHorizontal, size: 18),
                            label: Text(tr('Configure AI Models', 'Atur model AI')),
                          ),
                        ],
                      ],
                    ),
                    ),
                  ),
                ),
              if (isListening)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    JarvisSpacing.screenHorizontal,
                    4,
                    JarvisSpacing.screenHorizontal,
                    4,
                  ),
                  child: Container(
                    key: const Key('chat_voice_listening_banner'),
                    width: double.infinity,
                    constraints: BoxConstraints(maxHeight: bannerHeight),
                    decoration: BoxDecoration(
                      color: tokens.brandAccentContainer,
                      borderRadius: BorderRadius.circular(JarvisRadii.banner),
                      border: Border.all(color: tokens.brandAccent),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: LayoutBuilder(
                      builder: (context, space) => Row(
                      children: [
                        Icon(
                          LucideIcons.mic,
                          size: 18,
                          color: tokens.brandOnAccentContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.controller.isAwaitingAnswer
                                ? tr('Approve or reject?', 'Setuju atau tolak?')
                                : tr('Listening... it is sent when you stop', 'Mendengarkan... terkirim saat Anda selesai'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.brandOnAccentContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Very large text leaves no room on a narrow screen.
                        if (!widget.controller.isAwaitingAnswer &&
                            space.maxWidth >=
                                MediaQuery.textScalerOf(context).scale(200))
                          SpeechLanguageChip(
                            key: const Key('chat_speech_language'),
                            code: widget.controller.listeningCode,
                            color: tokens.brandOnAccentContainer,
                            onPressed:
                                widget.controller.switchListeningLanguage,
                          ),
                        TextButton(
                          key: const Key('chat_voice_cancel_button'),
                          onPressed: _cancelVoiceInput,
                          style: TextButton.styleFrom(
                            foregroundColor: tokens.brandOnAccentContainer,
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                          ),
                          child: Text(tr('Cancel', 'Batal')),
                        ),
                      ],
                    ),
                    ),
                    ),
                  ),
                ),
              if (voiceErrorMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    JarvisSpacing.screenHorizontal,
                    4,
                    JarvisSpacing.screenHorizontal,
                    4,
                  ),
                  child: Container(
                    key: const Key('chat_voice_error_banner'),
                    width: double.infinity,
                    constraints: BoxConstraints(maxHeight: bannerHeight),
                    decoration: BoxDecoration(
                      color: tokens.semanticWarningSurface,
                      borderRadius: BorderRadius.circular(JarvisRadii.banner),
                      border: Border.all(color: tokens.semanticWarningBorder),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                      children: [
                        Icon(
                          LucideIcons.micOff,
                          size: 18,
                          color: tokens.semanticWarning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            voiceErrorMessage,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.semanticWarning,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: widget.controller.clearVoiceError,
                          tooltip: tr('Dismiss', 'Tutup'),
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            LucideIcons.x,
                            size: 18,
                            color: tokens.semanticWarning,
                          ),
                        ),
                      ],
                    ),
                    ),
                  ),
                ),
              _buildComposer(
                context,
                isBusy: isComposerBusy,
                maxLines: inputLines,
              ),
            ],
          );
            },
          ),),
        ),
      );
      },
    );
  }
}

/// Questions to begin with.
List<String> get _suggestions => [
  tr('What should I do today?', 'Apa yang perlu saya kerjakan hari ini?'),
  tr(
    'Which deadlines come this week?',
    'Tenggat apa saja minggu ini?',
  ),
  tr(
    'How much did I spend this month?',
    'Berapa pengeluaran saya bulan ini?',
  ),
];

/// Round button at the end of the message field.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton.filled(
    tooltip: label,
    onPressed: onPressed,
    icon: Icon(icon, size: 20),
  );
}

class _LoadMoreButton extends StatelessWidget {
  const _LoadMoreButton({
    required this.buttonKey,
    required this.label,
    required this.isLoading,
    required this.errorMessage,
    required this.onPressed,
  });

  final Key buttonKey;
  final String label;
  final bool isLoading;
  final String? errorMessage;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final error = errorMessage;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: JarvisSpacing.sectionGap / 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                error,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.semanticDanger,
                ),
              ),
            ),
          Center(
            child: OutlinedButton(
              key: buttonKey,
              onPressed: isLoading ? null : onPressed,
              style: OutlinedButton.styleFrom(
                foregroundColor: tokens.brandAccent,
                side: BorderSide(color: tokens.borderStrong),
                minimumSize: const Size(48, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(JarvisRadii.pill),
                ),
              ),
              child: isLoading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: tokens.brandAccent,
                      ),
                    )
                  : Text(label),
            ),
          ),
        ],
      ),
    );
  }
}

class _UserMessageBubble extends StatelessWidget {
  const _UserMessageBubble({
    required this.message,
    required this.controller,
    required this.onLongPress,
  });

  final ChatMessageItem message;

  final ChatController controller;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.82,
        ),
        child: Material(
          color: tokens.brandAccentContainer,
          borderRadius: const BorderRadius.all(
            Radius.circular(JarvisRadii.card),
          ).copyWith(bottomRight: const Radius.circular(4)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
          onLongPress: onLongPress,
          child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (message.imageIds.isNotEmpty)
                MessagePhotos(
                  controller: controller,
                  conversationId: message.conversationId,
                  ids: message.imageIds,
                )
              else if (message.hasPhoto)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      LucideIcons.image,
                      size: 18,
                      color: tokens.brandOnAccentContainer,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      tr('Photo', 'Foto'),
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.brandOnAccentContainer,
                      ),
                    ),
                  ],
                ),
              if (message.hasPhoto && message.words.isNotEmpty)
                const SizedBox(height: 8),
              if (message.words.isNotEmpty)
                Text(
                  message.words,
                  style: textTheme.bodyLarge?.copyWith(
                    color: tokens.brandOnAccentContainer,
                  ),
                ),
            ],
          ),
          ),
          ),
        ),
      ),
    );
  }
}

/// A reply of the assistant with the actions it proposed or did.
class AssistantMessageBlock extends StatelessWidget {
  const AssistantMessageBlock({
    super.key,
    required this.message,
    required this.busyProposalIds,
    required this.isSpeaking,
    required this.onToggleSpeak,
    required this.onApprove,
    required this.onEditApprove,
    required this.onReject,
    required this.onUndo,
    required this.onEditCreated,
    this.onRetry,
    this.newFinance,
  });

  final ChatMessageItem message;

  /// For the form of an approval card.
  final FinanceController Function()? newFinance;

  /// Makes another reply. Null when this one cannot be replaced.
  final VoidCallback? onRetry;
  final Set<String> busyProposalIds;
  final bool isSpeaking;
  final Future<void> Function() onToggleSpeak;
  final Future<void> Function(String proposalId) onApprove;
  final Future<void> Function(
    String proposalId,
    Map<String, dynamic> overridePayload,
  ) onEditApprove;
  final Future<void> Function(String proposalId) onReject;
  final Future<void> Function(String proposalId) onUndo;
  final Future<void> Function(String proposalId, CreatedItem item)?
  onEditCreated;

  Future<void> Function()? _editCallback(InlineActionItem action) {
    final edit = onEditCreated;
    final created = action.createdItem;
    if (edit == null || created == null) {
      return null;
    }
    return () => edit(action.proposalId, created);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (message.toolStatuses.isNotEmpty) ...[
          _ToolStatusPill(badges: message.toolStatuses),
          const SizedBox(height: 8),
        ],
        if (message.content.isNotEmpty)
          MarkdownMessageText(
            key: Key('chat_markdown_${message.id}'),
            text: message.content,
            style: textTheme.bodyLarge?.copyWith(color: tokens.textPrimary),
          )
        else if (message.isStreaming)
          Text(
            tr('Thinking...', 'Berpikir...'),
            style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
          ),
        if (message.content.trim().isNotEmpty && !message.isStreaming) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              _CopyButton(
                key: Key('chat_copy_button_${message.id}'),
                words: message.content,
              ),
              _ReplyButton(
                key: Key('chat_speak_button_${message.id}'),
                icon: isSpeaking ? LucideIcons.circleStop : LucideIcons.volume2,
                label: isSpeaking
                    ? tr('Stop', 'Berhenti')
                    : tr('Listen', 'Dengarkan'),
                isActive: isSpeaking,
                onPressed: onToggleSpeak,
              ),
              if (onRetry case final retry?)
                _ReplyButton(
                  key: Key('chat_retry_button_${message.id}'),
                  icon: LucideIcons.refreshCw,
                  label: tr('Try again', 'Coba lagi'),
                  onPressed: retry,
                ),
            ],
          ),
        ],
        for (final action in message.inlineActions) ...[
          const SizedBox(height: 10),
          if (action.isApprovalCard)
            ApprovalActionCard(
              proposalId: action.proposalId,
              actionType: action.actionType,
              title:
                  action.createdItem?.displayTitle ??
                  (action.summary.isNotEmpty
                      ? action.summary
                      : action.actionType),
              payload: action.payload,
              status: action.status,
              isBusy: busyProposalIds.contains(action.proposalId),
              onApprove: () => onApprove(action.proposalId),
              onEditApprove: (overridePayload) =>
                  onEditApprove(action.proposalId, overridePayload),
              result: action.result,
              onReject: () => onReject(action.proposalId),
              onEditResult: _editCallback(action),
              newFinance: newFinance,
            )
          else
            ExecutedActionStrip(
              proposalId: action.proposalId,
              actionType: action.actionType,
              summary: action.createdItem?.displayTitle ?? action.summary,
              canUndo: action.canUndo,
              status: action.status,
              detail: doneActionDetail(action.actionType, action.payload),
              isBusy: busyProposalIds.contains(action.proposalId),
              onUndo: () => onUndo(action.proposalId),
              onEdit: _editCallback(action),
            ),
        ],
      ],
    );
  }
}

/// Copies a reply. A tick says so for a moment, where a message would cover the
/// field.
class _CopyButton extends StatefulWidget {
  const _CopyButton({super.key, required this.words});

  final String words;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.words));
    _tick?.cancel();
    setState(() {
      _tick = Timer(const Duration(seconds: 2), () {
        setState(() => _tick = null);
      });
    });
  }

  @override
  Widget build(BuildContext context) => _ReplyButton(
    icon: _tick == null ? LucideIcons.copy : LucideIcons.check,
    label: _tick == null ? tr('Copy', 'Salin') : tr('Copied', 'Disalin'),
    isActive: _tick != null,
    onPressed: _copy,
  );
}

class _ReplyButton extends StatelessWidget {
  const _ReplyButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isActive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool isActive;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    color: isActive
        ? context.jarvis.brandAccent
        : context.jarvis.textSecondary,
    icon: Icon(icon, size: 18),
  );
}

class _ToolStatusPill extends StatelessWidget {
  const _ToolStatusPill({required this.badges});

  final List<ToolStatusBadge> badges;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final hasRunning = badges.any((b) => b.state == 'running');
    final hasFailed = badges.any((b) => b.state == 'failed');
    // The assistant asks the user something before it goes on.
    final hasQuestion = badges.any((b) => b.state == 'asking');
    final toolsLabel = {for (final badge in badges) toolName(badge.tool)}.join(' · ');

    final icon = hasFailed
        ? Icon(LucideIcons.circleAlert, size: 15, color: tokens.semanticDanger)
        : hasRunning
        ? SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: tokens.brandAccent,
            ),
          )
        : hasQuestion
        ? Icon(
            LucideIcons.circleQuestionMark,
            size: 15,
            color: tokens.textSecondary,
          )
        : Icon(LucideIcons.check, size: 15, color: tokens.semanticSuccess);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: tokens.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(JarvisRadii.badge),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              toolsLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
