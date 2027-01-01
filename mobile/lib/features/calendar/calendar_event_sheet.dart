import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'calendar_labels.dart';

/// Opens a link outside the app and tells whether that worked.
typedef OpenExternalUrl = Future<bool> Function(Uri uri);

Future<bool> openInExternalApp(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

Future<void> showCalendarEventSheet(
  BuildContext context,
  CalendarEventItem event, {
  required OpenExternalUrl openUrl,
  Future<bool> Function()? onOpen,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) =>
        _EventSheet(event: event, openUrl: openUrl, onOpen: onOpen),
  );
}

class _EventSheet extends StatefulWidget {
  const _EventSheet({
    required this.event,
    required this.openUrl,
    this.onOpen,
  });

  /// For an event that has no link of its own.
  final Future<bool> Function()? onOpen;

  final CalendarEventItem event;
  final OpenExternalUrl openUrl;

  @override
  State<_EventSheet> createState() => _EventSheetState();
}

class _EventSheetState extends State<_EventSheet> {
  bool _openFailed = false;

  /// The link of the event, only when it is a web address.
  Uri? get _link {
    final uri = Uri.tryParse(widget.event.htmlLink?.trim() ?? '');
    return uri != null && (uri.isScheme('http') || uri.isScheme('https'))
        ? uri
        : null;
  }

  Future<void> _open(Uri? uri) async {
    setState(() => _openFailed = false);
    var opened = false;
    try {
      opened = uri == null
          ? await widget.onOpen!()
          : await widget.openUrl(uri);
    } catch (e) {
      debugPrint(
        tr(
          'Calendar link could not be opened: $e',
          'Tautan kalender tidak bisa dibuka: $e',
        ),
      );
    }
    if (mounted && !opened) {
      setState(() => _openFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final event = widget.event;
    final location = event.location?.trim() ?? '';
    final notes = event.description?.trim() ?? '';
    final link = _link;

    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: tokens.textSecondary),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: textTheme.bodyLarge)),
        ],
      ),
    );

    return SafeArea(
      child: SingleChildScrollView(
        key: const Key('calendar_event_sheet'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(event.summary, style: textTheme.titleLarge),
                  line(LucideIcons.clock, whenLabel(event)),
                  if (location.isNotEmpty) line(LucideIcons.mapPin, location),
                  if (notes.isNotEmpty) line(LucideIcons.text, notes),
                ],
              ),
            ),
            if (link != null || widget.onOpen != null) ...[
              const SizedBox(height: 24),
              MainButton(
                key: const Key('calendar_event_open'),
                label: tr('Open in calendar', 'Buka di kalender'),
                onPressed: () => _open(link),
              ),
            ],
            if (_openFailed) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  tr(
                    'Could not open the calendar link',
                    'Tautan kalender tidak bisa dibuka',
                  ),
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: tokens.semanticDanger,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
