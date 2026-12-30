import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../chat/chat_screen.dart';
import 'quick_voice_controller.dart';

/// Shows one spoken request and its reply.
class QuickVoiceSheet extends StatelessWidget {
  const QuickVoiceSheet({
    super.key,
    required this.controller,
    required this.onDone,
    required this.onOpenChat,
  });

  final QuickVoiceController controller;
  final VoidCallback onDone;
  final VoidCallback onOpenChat;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final tokens = context.jarvis;
      final textTheme = Theme.of(context).textTheme;
      final phase = controller.phase;
      final transcript = controller.transcript;
      final chat = controller.host?.chat;
      final reply = controller.reply;
      final status = switch (phase) {
        QuickVoicePhase.listening => tr('Listening…', 'Mendengarkan…'),
        QuickVoicePhase.waiting => tr('Starting $assistantName…', 'Menyiapkan $assistantName…'),
        QuickVoicePhase.sending => tr('Asking $assistantName…', 'Bertanya ke $assistantName…'),
        QuickVoicePhase.answered => assistantName,
        QuickVoicePhase.savedAsTask => tr('Saved as a task', 'Disimpan sebagai tugas'),
        QuickVoicePhase.failed => tr('Not done', 'Belum berhasil'),
      };
      final isBusy =
          phase == QuickVoicePhase.waiting || phase == QuickVoicePhase.sending;

      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (isBusy)
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: tokens.brandAccent,
                    ),
                  )
                else
                  Icon(
                    switch (phase) {
                      QuickVoicePhase.failed => LucideIcons.circleAlert,
                      QuickVoicePhase.listening => LucideIcons.mic,
                      _ => LucideIcons.circleCheck,
                    },
                    size: 22,
                    color: phase == QuickVoicePhase.failed
                        ? tokens.semanticDanger
                        : tokens.brandAccent,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      key: const Key('quick_voice_status'),
                      style: textTheme.titleMedium,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      transcript.isEmpty
                          ? tr('Say what $assistantName should do.', 'Ucapkan apa yang harus dikerjakan $assistantName.')
                          : '“$transcript”',
                      key: const Key('quick_voice_transcript'),
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w400,
                        color: transcript.isEmpty
                            ? tokens.textSecondary
                            : tokens.textPrimary,
                      ),
                    ),
                    if (chat != null && reply != null) ...[
                      const SizedBox(height: 14),
                      AssistantMessageBlock(
                        message: reply,
                        busyProposalIds: chat.busyProposalIds,
                        isSpeaking: chat.speakingMessageId == reply.id,
                        onToggleSpeak: () => chat.speakMessage(reply),
                        onApprove: chat.approveInlineAction,
                        onEditApprove: (id, payload) => chat
                            .approveInlineAction(id, payloadOverride: payload),
                        onReject: chat.rejectInlineAction,
                        onUndo: chat.undoInlineAction,
                        onEditCreated: null,
                      ),
                    ],
                    // After a reply this is about one of its buttons.
                    if (controller.error ??
                            (phase == QuickVoicePhase.answered
                                ? chat?.errorMessage
                                : null)
                        case final error?) ...[
                      const SizedBox(height: 10),
                      Text(
                        error,
                        key: const Key('quick_voice_error'),
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.semanticDanger,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            ..._buttons(phase),
          ],
        ),
      );
    },
  );

  List<Widget> _buttons(QuickVoicePhase phase) {
    const minimumSize = Size(0, JarvisSpacing.minTouchTarget);
    Widget filled(String key, String label, VoidCallback onPressed) =>
        FilledButton(
          key: Key(key),
          onPressed: onPressed,
          style: FilledButton.styleFrom(minimumSize: minimumSize),
          child: Text(label),
        );
    Widget outlined(String key, String label, VoidCallback onPressed) =>
        OutlinedButton(
          key: Key(key),
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(minimumSize: minimumSize),
          child: Text(label),
        );
    Widget row(Widget first, Widget second) => Row(
      children: [
        Expanded(child: first),
        const SizedBox(width: JarvisSpacing.buttonGap),
        Expanded(child: second),
      ],
    );
    final again = outlined(
      'quick_voice_again_button',
      phase == QuickVoicePhase.failed ? tr('Try Again', 'Coba lagi') : tr('Ask Again', 'Tanya lagi'),
      controller.listen,
    );
    final done = filled('quick_voice_done_button', tr('Done', 'Selesai'), onDone);

    return switch (phase) {
      QuickVoicePhase.listening => [
        row(
          outlined('quick_voice_cancel_button', tr('Cancel', 'Batal'), onDone),
          filled('quick_voice_send_button', tr('Send', 'Kirim'), controller.finishListening),
        ),
      ],
      QuickVoicePhase.waiting || QuickVoicePhase.sending => const [],
      QuickVoicePhase.savedAsTask => [row(again, done)],
      QuickVoicePhase.answered => [
        row(again, done),
        TextButton(
          key: const Key('quick_voice_open_chat_button'),
          onPressed: onOpenChat,
          child: Text(tr('Open Chat', 'Buka percakapan')),
        ),
      ],
      QuickVoicePhase.failed => [
        if (controller.host != null && controller.transcript.isNotEmpty) ...[
          filled(
            'quick_voice_save_task_button',
            tr('Save as Task', 'Simpan sebagai tugas'),
            controller.saveAsTask,
          ),
          const SizedBox(height: JarvisSpacing.buttonGap),
        ],
        row(again, outlined('quick_voice_close_button', tr('Close', 'Tutup'), onDone)),
      ],
    };
  }
}
