import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../core/utils/action_labels.dart';
import '../../core/utils/action_titles.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../shared/widgets/action_cards.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/markdown_message_text.dart';
import '../tasks/confirm_delete_dialog.dart';
import 'chat_controller.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.controller,
    this.onOpenAiSettings,
    this.onEditCreated,
  });

  final ChatController controller;
  final VoidCallback? onOpenAiSettings;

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

  @override
  void initState() {
    super.initState();
    _lastScrollSignature = _computeScrollSignature();
    _lastMessageId = widget.controller.messages.lastOrNull?.id;
    widget.controller.addListener(_handleControllerChanged);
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
    widget.controller.removeListener(_handleControllerChanged);
    _inputController.dispose();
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

  void _handleControllerChanged() {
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

  Future<void> _sendMessage() async {
    final text = _inputController.text;
    if (text.trim().isEmpty ||
        widget.controller.isStreaming ||
        widget.controller.isLoadingMessages ||
        widget.controller.isAnalyzingImage) {
      return;
    }
    if (widget.controller.isListening) {
      await widget.controller.stopListening();
    }
    final ok = await widget.controller.sendMessage(text);
    if (ok && mounted) {
      _inputController.clear();
    }
  }

  Future<void> _openVisionCaptureSheet() async {
    if (widget.controller.isStreaming || widget.controller.isAnalyzingImage) {
      return;
    }
    final initialDraft = _inputController.text.trim();
    final selection = await showModalBottomSheet<_VisionCaptureSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _VisionCaptureSheet(initialPrompt: initialDraft),
    );
    if (selection == null || !mounted) {
      return;
    }
    final ok = await widget.controller.analyzePickedImage(
      source: selection.source,
      mode: selection.mode,
      prompt: selection.prompt,
    );
    if (ok &&
        mounted &&
        initialDraft.isNotEmpty &&
        _inputController.text.trim() == initialDraft) {
      _inputController.clear();
    }
  }

  Future<void> _toggleVoiceInput() async {
    await widget.controller.toggleListening(
      onTranscript: (words) {
        if (!mounted) {
          return;
        }
        _inputController.text = words;
        _inputController.selection = TextSelection.collapsed(
          offset: words.length,
        );
      },
    );
  }

  Future<void> _cancelVoiceInput() async {
    await widget.controller.cancelListening();
    if (mounted) {
      _inputController.clear();
    }
  }

  Future<void> _openConversationSheet() async {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) {
              final conversations = widget.controller.conversations;
              final activeId = widget.controller.activeConversation?.id;
              final hasMore = widget.controller.hasMoreConversations;

              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('Conversations', 'Percakapan'),
                            textScaler: MediaQuery.textScalerOf(
                              context,
                            ).clamp(maxScaleFactor: 1.3),
                            style: textTheme.titleLarge,
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            Navigator.of(sheetContext).pop();
                            await widget.controller.createNewConversation();
                          },
                          child: Text(tr('New', 'Buat baru')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (conversations.isEmpty &&
                        widget.controller.isLoadingConversations)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: tokens.brandAccent,
                          ),
                        ),
                      )
                    else if (conversations.isEmpty && !hasMore)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          tr('No conversations yet. Start a new chat.', 'Belum ada percakapan.'),
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: conversations.length + (hasMore ? 1 : 0),
                          separatorBuilder: (_, _) => const SizedBox.shrink(),
                          itemBuilder: (context, index) {
                            if (index == conversations.length) {
                              return _LoadMoreButton(
                                buttonKey: const Key('conversations_load_more'),
                                label: tr('Show more', 'Tampilkan lagi'),
                                isLoading: widget
                                    .controller
                                    .isLoadingMoreConversations,
                                errorMessage:
                                    widget.controller.moreConversationsError,
                                onPressed:
                                    widget.controller.loadMoreConversations,
                              );
                            }
                            final item = conversations[index];
                            final isSelected = item.id == activeId;
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                LucideIcons.messageCircle,
                                size: 18,
                                color: isSelected
                                    ? tokens.brandAccent
                                    : tokens.textSecondary,
                              ),
                              title: Text(
                                _titleOf(item)!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodyLarge?.copyWith(
                                  color: isSelected
                                      ? tokens.brandAccent
                                      : tokens.textPrimary,
                                ),
                              ),
                              trailing: IconButton(
                                tooltip: tr('Delete', 'Hapus'),
                                icon: Icon(
                                  LucideIcons.trash2,
                                  size: 20,
                                  color: tokens.textMuted,
                                ),
                                onPressed: () async {
                                  if (await confirmDelete(
                                    context,
                                    kind: tr('conversation', 'percakapan'),
                                    name: _titleOf(item)!,
                                  )) {
                                    await widget.controller.deleteConversation(
                                      item.id,
                                    );
                                  }
                                },
                              ),
                              onTap: () async {
                                Navigator.of(sheetContext).pop();
                                await widget.controller.selectConversation(
                                  item.id,
                                );
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildComposer(
    BuildContext context, {
    required bool isBusy,
    required int maxLines,
  }) {
    final controller = widget.controller;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Material(
        color: context.jarvis.bgSurface,
        borderRadius: BorderRadius.circular(26),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                key: const Key('chat_camera_button'),
                tooltip: tr('Add a photo', 'Tambah foto'),
                onPressed: isBusy ? null : _openVisionCaptureSheet,
                icon: controller.isAnalyzingImage
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(LucideIcons.image, size: 22),
              ),
              Expanded(
                child: TextField(
                  key: const Key('chat_input_field'),
                  controller: _inputController,
                  minLines: 1,
                  maxLines: maxLines,
                  textInputAction: TextInputAction.send,
                  textCapitalization: TextCapitalization.sentences,
                  onSubmitted: (_) => _sendMessage(),
                  decoration: InputDecoration(
                    hintText: tr('Message $assistantName...', 'Tulis pesan'),
                    hintMaxLines: 1,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              // The microphone gives way to the send button once there is text.
              ListenableBuilder(
                listenable: _inputController,
                builder: (context, _) =>
                    _inputController.text.trim().isEmpty &&
                        !controller.isStreaming
                    ? _RoundButton(
                        key: const Key('chat_mic_button'),
                        icon: controller.isListening
                            ? LucideIcons.square
                            : LucideIcons.mic,
                        label: controller.isListening
                            ? tr('Stop listening', 'Berhenti mendengarkan')
                            : tr('Speak a message', 'Ucapkan pesan'),
                        onPressed: isBusy ? null : _toggleVoiceInput,
                      )
                    : _RoundButton(
                        key: const Key('chat_send_button'),
                        icon: LucideIcons.arrowUp,
                        label: tr('Send message', 'Kirim pesan'),
                        isBusy: controller.isStreaming,
                        onPressed: isBusy || controller.isLoadingMessages
                            ? null
                            : _sendMessage,
                      ),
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
        final activeTitle = _titleOf(widget.controller.activeConversation);
        final messages = widget.controller.messages;
        final errorMessage = widget.controller.errorMessage;
        final errorCode = widget.controller.errorCode;
        final isListening = widget.controller.isListening;
        final isAnalyzingImage = widget.controller.isAnalyzingImage;
        final isComposerBusy = widget.controller.isStreaming || isAnalyzingImage;
        final voiceErrorMessage = widget.controller.voiceErrorMessage;
        final autoReadReplies = widget.controller.autoReadReplies;
        final speakingMessageId = widget.controller.speakingMessageId;

        return Material(
          color: tokens.bgCanvas,
          child: SafeArea(
            bottom: false,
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
                    onPressed: () => widget.controller.toggleAutoReadReplies(),
                    tooltip: autoReadReplies
                        ? tr('Auto-read replies: ON', 'Jawaban dibacakan: nyala')
                        : tr(
                            'Auto-read replies: OFF',
                            'Jawaban dibacakan: mati',
                          ),
                    color: autoReadReplies ? tokens.brandAccent : null,
                    icon: Icon(
                      autoReadReplies
                          ? LucideIcons.volume2
                          : LucideIcons.volumeX,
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
                    onPressed: _openConversationSheet,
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
                            ],
                          ),
                        ),
                      )
                    : Align(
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
                              return _UserMessageBubble(message: message);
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
                            );
                          },
                        ),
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
                      child: Row(
                      children: [
                        Icon(
                          LucideIcons.mic,
                          size: 18,
                          color: tokens.brandOnAccentContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('Listening... Speak now', 'Mendengarkan... silakan bicara'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.brandOnAccentContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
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
          ),
        ),
      );
      },
    );
  }
}

/// A conversation has the title of the server until its first message names it.
String? _titleOf(ConversationSummary? conversation) =>
    conversation?.title == 'New Conversation'
    ? tr('New conversation', 'Percakapan baru')
    : conversation?.title;

/// Round button at the end of the message field.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isBusy = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool isBusy;

  @override
  Widget build(BuildContext context) => IconButton.filled(
    tooltip: label,
    onPressed: isBusy ? null : onPressed,
    icon: isBusy
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon, size: 20),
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

class _VisionCaptureSelection {
  const _VisionCaptureSelection({
    required this.source,
    required this.mode,
    required this.prompt,
  });

  final VisionImageSource source;
  final String mode;
  final String prompt;
}

class _VisionCaptureSheet extends StatefulWidget {
  const _VisionCaptureSheet({required this.initialPrompt});

  final String initialPrompt;

  @override
  State<_VisionCaptureSheet> createState() => _VisionCaptureSheetState();
}

class _VisionCaptureSheetState extends State<_VisionCaptureSheet> {
  List<({String value, String label, Key key})> get _modes => [
    (value: 'auto', label: tr('Auto', 'Otomatis'), key: Key('vision_mode_auto')),
    (value: 'receipt', label: tr('Receipt', 'Struk'), key: Key('vision_mode_receipt')),
    (value: 'note', label: tr('Note', 'Catatan'), key: Key('vision_mode_note')),
    (value: 'document', label: tr('Document', 'Dokumen'), key: Key('vision_mode_document')),
  ];

  late final TextEditingController _promptController;
  String _selectedMode = 'auto';

  @override
  void initState() {
    super.initState();
    _promptController = TextEditingController(text: widget.initialPrompt);
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  void _submit(VisionImageSource source) {
    Navigator.of(context).pop(
      _VisionCaptureSelection(
        source: source,
        mode: _selectedMode,
        prompt: _promptController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 20 + bottomInset),
        child: SizedBox(
          key: const Key('vision_capture_sheet'),
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Scan Photo', 'Pindai foto'), style: textTheme.titleMedium),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in _modes)
                    ChoicePill(
                      key: option.key,
                      label: option.label,
                      isSelected: _selectedMode == option.value,
                      onTap: () => setState(() => _selectedMode = option.value),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('vision_prompt_field'),
                controller: _promptController,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: tr('Optional note or instruction...', 'Keterangan (boleh kosong)'),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('vision_take_photo_btn'),
                  onPressed: () => _submit(VisionImageSource.camera),
                  icon: const Icon(LucideIcons.camera, size: 18),
                  label: Text(tr('Take Photo', 'Ambil foto')),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('vision_gallery_btn'),
                  onPressed: () => _submit(VisionImageSource.gallery),
                  icon: const Icon(LucideIcons.images, size: 18),
                  label: Text(tr('Choose from Gallery', 'Pilih dari galeri')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UserMessageBubble extends StatelessWidget {
  const _UserMessageBubble({required this.message});

  final ChatMessageItem message;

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
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: tokens.brandAccentContainer,
            borderRadius: const BorderRadius.all(
              Radius.circular(JarvisRadii.card),
            ).copyWith(bottomRight: const Radius.circular(4)),
          ),
          child: Text(
            message.content,
            style: textTheme.bodyLarge?.copyWith(
              color: tokens.brandOnAccentContainer,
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
  });

  final ChatMessageItem message;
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
          TextButton.icon(
            key: Key('chat_speak_button_${message.id}'),
            onPressed: onToggleSpeak,
            style: TextButton.styleFrom(
              foregroundColor: isSpeaking
                  ? tokens.brandAccent
                  : tokens.textSecondary,
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: Icon(
              isSpeaking
                  ? LucideIcons.circleStop
                  : LucideIcons.volume2,
              size: 16,
            ),
            label: Text(
              isSpeaking ? tr('Stop', 'Berhenti') : tr('Listen', 'Dengarkan'),
              style: textTheme.labelMedium?.copyWith(
                color: isSpeaking ? tokens.brandAccent : tokens.textSecondary,
              ),
            ),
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
              onReject: () => onReject(action.proposalId),
              onEditResult: _editCallback(action),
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

class _ToolStatusPill extends StatelessWidget {
  const _ToolStatusPill({required this.badges});

  final List<ToolStatusBadge> badges;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final hasRunning = badges.any((b) => b.state == 'running');
    final hasFailed = badges.any((b) => b.state == 'failed');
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
