import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import 'calendar_labels.dart';

/// Opens a link outside the app and tells whether that worked.
typedef OpenExternalUrl = Future<bool> Function(Uri uri);

Future<bool> openInExternalApp(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

Future<void> showCalendarEventSheet(
  BuildContext context,
  CalendarEventItem event, {
  required OpenExternalUrl openUrl,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.jarvis.bgSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(JarvisRadii.card),
      ),
    ),
    builder: (_) => _EventSheet(event: event, openUrl: openUrl),
  );
}

class _EventSheet extends StatefulWidget {
  const _EventSheet({required this.event, required this.openUrl});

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

  Future<void> _open(Uri uri) async {
    setState(() => _openFailed = false);
    var opened = false;
    try {
      opened = await widget.openUrl(uri);
    } catch (e) {
      debugPrint(tr('Calendar link could not be opened: $e', 'Tautan kalender tidak bisa dibuka: $e'));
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

    return SingleChildScrollView(
      key: const Key('calendar_event_sheet'),
      padding: const EdgeInsets.all(20),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(event.summary, style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(
                    whenLabel(event),
                    style: textTheme.bodyMedium?.copyWith(
                      color: tokens.brandAccent,
                    ),
                  ),
                  if (location.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(location, style: textTheme.bodyMedium),
                  ],
                  if (notes.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      notes,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (link != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('calendar_event_open'),
                onPressed: () => _open(link),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
                ),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(tr('Open in calendar', 'Buka di kalender')),
              ),
            ],
            if (_openFailed) ...[
              const SizedBox(height: 8),
              Text(
                tr('Could not open the calendar link', 'Tautan kalender tidak bisa dibuka'),
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.semanticDanger,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
