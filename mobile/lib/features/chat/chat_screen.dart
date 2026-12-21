import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/action_cards.dart';
import 'chat_controller.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.controller,
    this.onOpenAiSettings,
  });

  final ChatController controller;
  final VoidCallback? onOpenAiSettings;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _lastScrollSignature = '';
  bool _scrollScheduled = false;
  bool _pendingAnimate = false;

  @override
  void initState() {
    super.initState();
    _lastScrollSignature = _computeScrollSignature();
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
      return '0:${widget.controller.isStreaming}';
    }
    final last = messages.last;
    return '${messages.length}:${last.id}:${last.content.length}:'
        '${last.inlineActions.length}:${last.toolStatuses.length}:'
        '${widget.controller.isStreaming}';
  }

  void _handleControllerChanged() {
    final signature = _computeScrollSignature();
    if (signature == _lastScrollSignature) {
      return;
    }
    final previousCount =
        int.tryParse(_lastScrollSignature.split(':').first) ?? 0;
    final currentCount = widget.controller.messages.length;
    _lastScrollSignature = signature;

    if (currentCount == 0) {
      return;
    }

    final shouldAnimate =
        previousCount > 0 &&
        !widget.controller.isStreaming &&
        currentCount > previousCount;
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
    final target = position.maxScrollExtent;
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
    if (text.trim().isEmpty || widget.controller.isStreaming) {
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
      backgroundColor: tokens.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) {
              final conversations = widget.controller.conversations;
              final activeId = widget.controller.activeConversation?.id;

              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Conversations',
                            style: textTheme.titleMedium,
                          ),
                        ),
                        FilledButton(
                          onPressed: () async {
                            Navigator.of(sheetContext).pop();
                            await widget.controller.createNewConversation();
                          },
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          child: const Text('+ New Chat'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (conversations.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          'No conversations yet. Start a new chat.',
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: conversations.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final item = conversations[index];
                            final isSelected = item.id == activeId;
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              leading: Icon(
                                isSelected
                                    ? Icons.chat_bubble
                                    : Icons.chat_bubble_outline,
                                size: 18,
                                color: isSelected
                                    ? tokens.brandAccent
                                    : tokens.textSecondary,
                              ),
                              title: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodyLarge?.copyWith(
                                  color: isSelected
                                      ? tokens.brandAccent
                                      : tokens.textPrimary,
                                ),
                              ),
                              trailing: IconButton(
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 20,
                                  color: tokens.textMuted,
                                ),
                                onPressed: () async {
                                  await widget.controller.deleteConversation(
                                    item.id,
                                  );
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

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final activeTitle =
            widget.controller.activeConversation?.title ?? 'JARVIS Chat';
        final messages = widget.controller.messages;
        final errorMessage = widget.controller.errorMessage;
        final errorCode = widget.controller.errorCode;
        final isListening = widget.controller.isListening;
        final voiceErrorMessage = widget.controller.voiceErrorMessage;
        final autoReadReplies = widget.controller.autoReadReplies;
        final speakingMessageId = widget.controller.speakingMessageId;

        return SafeArea(
          bottom: false,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(8, 8, 16, 10),
                decoration: BoxDecoration(
                  color: tokens.bgCanvas,
                  border: Border(
                    bottom: BorderSide(color: tokens.borderSubtle),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      key: const Key('chat_drawer_button'),
                      onPressed: _openConversationSheet,
                      icon: Icon(Icons.menu, color: tokens.textPrimary),
                      tooltip: 'Conversations',
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activeTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 1),
                          Text(
                            'SSE Streaming · smart slot',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      key: const Key('chat_auto_read_button'),
                      onPressed: () =>
                          widget.controller.toggleAutoReadReplies(),
                      tooltip: autoReadReplies
                          ? 'Auto-read replies: ON'
                          : 'Auto-read replies: OFF',
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 44,
                      ),
                      style: IconButton.styleFrom(
                        backgroundColor: autoReadReplies
                            ? tokens.brandAccentContainer
                            : Colors.transparent,
                        foregroundColor: autoReadReplies
                            ? tokens.brandAccent
                            : tokens.textSecondary,
                      ),
                      icon: Icon(
                        autoReadReplies
                            ? Icons.volume_up
                            : Icons.volume_off_outlined,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 4),
                    OutlinedButton(
                      key: const Key('chat_new_button'),
                      onPressed: widget.controller.isStreaming
                          ? null
                          : () => widget.controller.createNewConversation(),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: tokens.bgSurfaceRaised,
                        foregroundColor: tokens.textPrimary,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        side: BorderSide(color: tokens.borderStrong),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(JarvisRadii.pill),
                        ),
                      ),
                      child: const Text('+ New'),
                    ),
                  ],
                ),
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
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: tokens.brandAccentContainer,
                                  borderRadius: BorderRadius.circular(
                                    JarvisRadii.card,
                                  ),
                                ),
                                child: Icon(
                                  Icons.chat_bubble_outline,
                                  color: tokens.brandOnAccentContainer,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Ask JARVIS anything',
                                style: textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Create tasks, schedule reminders, or review proposed actions inline.',
                                textAlign: TextAlign.center,
                                style: textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(
                          JarvisSpacing.screenHorizontal,
                          14,
                          JarvisSpacing.screenHorizontal,
                          16,
                        ),
                        itemCount: messages.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: JarvisSpacing.sectionGap),
                        itemBuilder: (context, index) {
                          final message = messages[index];
                          if (message.role == 'user') {
                            return _UserMessageBubble(message: message);
                          }
                          return _AssistantMessageBlock(
                            message: message,
                            busyProposalIds: widget.controller.busyProposalIds,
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
                          );
                        },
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
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: tokens.semanticDangerSurface,
                      borderRadius: BorderRadius.circular(JarvisRadii.banner),
                      border: Border.all(color: tokens.semanticDangerBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.error_outline,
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
                        if (errorCode == 'LLM_NOT_CONFIGURED') ...[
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
                            icon: const Icon(Icons.tune, size: 18),
                            label: const Text('Configure AI Models'),
                          ),
                        ],
                      ],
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.brandAccentContainer,
                      borderRadius: BorderRadius.circular(JarvisRadii.banner),
                      border: Border.all(color: tokens.brandAccent),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.mic,
                          size: 18,
                          color: tokens.brandOnAccentContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Listening... Speak now',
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
                          child: const Text('Cancel'),
                        ),
                      ],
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.semanticWarningSurface,
                      borderRadius: BorderRadius.circular(JarvisRadii.banner),
                      border: Border.all(color: tokens.semanticWarningBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.mic_off_outlined,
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
                          tooltip: 'Dismiss',
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: tokens.semanticWarning,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  JarvisSpacing.screenHorizontal,
                  8,
                  JarvisSpacing.screenHorizontal,
                  12,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SizedBox(
                      width: JarvisSpacing.minTouchTarget,
                      height: JarvisSpacing.minTouchTarget,
                      child: OutlinedButton(
                        key: const Key('chat_mic_button'),
                        onPressed: widget.controller.isStreaming
                            ? null
                            : _toggleVoiceInput,
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          backgroundColor: isListening
                              ? tokens.brandAccentContainer
                              : tokens.bgSurfaceRaised,
                          foregroundColor: isListening
                              ? tokens.brandAccent
                              : tokens.textPrimary,
                          side: BorderSide(
                            color: isListening
                                ? tokens.brandAccent
                                : tokens.borderStrong,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              JarvisRadii.banner,
                            ),
                          ),
                        ),
                        child: Icon(
                          isListening ? Icons.mic : Icons.mic_none,
                          size: 20,
                        ),
                      ),
                    ),
                    const SizedBox(width: JarvisSpacing.buttonGap),
                    Expanded(
                      child: TextField(
                        key: const Key('chat_input_field'),
                        controller: _inputController,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendMessage(),
                        decoration: const InputDecoration(
                          hintText: 'Message JARVIS...',
                        ),
                      ),
                    ),
                    const SizedBox(width: JarvisSpacing.buttonGap),
                    SizedBox(
                      width: JarvisSpacing.minTouchTarget,
                      height: JarvisSpacing.minTouchTarget,
                      child: FilledButton(
                        key: const Key('chat_send_button'),
                        onPressed: widget.controller.isStreaming
                            ? null
                            : _sendMessage,
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              JarvisRadii.banner,
                            ),
                          ),
                        ),
                        child: widget.controller.isStreaming
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: tokens.brandOnAccent,
                                ),
                              )
                            : const Icon(Icons.arrow_forward, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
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
            borderRadius: BorderRadius.circular(JarvisRadii.card),
            border: Border.all(color: tokens.brandAccent),
          ),
          child: Text(
            message.content,
            style: textTheme.bodyMedium?.copyWith(color: tokens.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _AssistantMessageBlock extends StatelessWidget {
  const _AssistantMessageBlock({
    required this.message,
    required this.busyProposalIds,
    required this.isSpeaking,
    required this.onToggleSpeak,
    required this.onApprove,
    required this.onEditApprove,
    required this.onReject,
    required this.onUndo,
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
          Text(
            message.content,
            style: textTheme.bodyMedium?.copyWith(color: tokens.textPrimary),
          )
        else if (message.isStreaming)
          Text(
            'Thinking...',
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
                  ? Icons.stop_circle_outlined
                  : Icons.volume_up_outlined,
              size: 16,
            ),
            label: Text(
              isSpeaking ? 'Stop' : 'Listen',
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
              title: action.summary.isNotEmpty
                  ? action.summary
                  : action.actionType,
              riskLevel: action.riskLevel,
              payload: action.payload,
              status: action.status,
              isBusy: busyProposalIds.contains(action.proposalId),
              onApprove: () => onApprove(action.proposalId),
              onEditApprove: (overridePayload) =>
                  onEditApprove(action.proposalId, overridePayload),
              onReject: () => onReject(action.proposalId),
            )
          else
            ExecutedActionStrip(
              proposalId: action.proposalId,
              actionType: action.actionType,
              summary: action.summary,
              canUndo: action.canUndo,
              status: action.status,
              isBusy: busyProposalIds.contains(action.proposalId),
              onUndo: () => onUndo(action.proposalId),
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
    final toolsLabel = badges.map((b) => b.tool).join(' · ');

    final icon = hasFailed
        ? Icon(Icons.error_outline, size: 15, color: tokens.semanticDanger)
        : hasRunning
        ? SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: tokens.brandAccent,
            ),
          )
        : Icon(Icons.check, size: 15, color: tokens.semanticSuccess);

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
