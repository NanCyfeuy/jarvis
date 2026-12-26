import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import 'activity_controllers.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

enum _ExportPeriod { month, year, custom, all }

typedef CsvShareCallback =
    Future<ShareResult> Function(Uint8List bytes, String filename);

/// Shares [bytes] as a file called [filename].
Future<ShareResult> shareCsvFile(Uint8List bytes, String filename) {
  return SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'text/csv')],
      // XFile.fromData ignores its own name outside the web.
      fileNameOverrides: [filename],
    ),
  );
}

/// Exports transactions (and optionally transfers) as CSV via the system share sheet.
class ExportCsvScreen extends StatefulWidget {
  const ExportCsvScreen({
    super.key,
    required this.controller,
    this.shareFile,
  });

  final FinanceController controller;
  final CsvShareCallback? shareFile;

  @override
  State<ExportCsvScreen> createState() => _ExportCsvScreenState();
}

class _ExportCsvScreenState extends State<ExportCsvScreen> {
  _ExportPeriod _period = _ExportPeriod.month;
  late DateTime _customStart;
  late DateTime _customEnd;
  String? _walletId;
  bool _includeTransfers = true;
  bool _exporting = false;
  String? _error;
  String? _status;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _customStart = DateTime(now.year, now.month, 1);
    _customEnd = DateTime(now.year, now.month, now.day);
  }

  (String?, String?) _dateRange() {
    final now = DateTime.now();
    return switch (_period) {
      _ExportPeriod.month => (
        dateParam(DateTime(now.year, now.month, 1)),
        dateParam(DateTime(now.year, now.month + 1, 0)),
      ),
      _ExportPeriod.year => (
        dateParam(DateTime(now.year, 1, 1)),
        dateParam(DateTime(now.year, 12, 31)),
      ),
      _ExportPeriod.custom => (dateParam(_customStart), dateParam(_customEnd)),
      _ExportPeriod.all => (null, null),
    };
  }

  Future<void> _pickCustomDate({required bool isStart}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart ? _customStart : _customEnd,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() {
        if (isStart) {
          _customStart = picked;
        } else {
          _customEnd = picked;
        }
      });
    }
  }

  Future<void> _export() async {
    if (_exporting) {
      return;
    }
    if (_period == _ExportPeriod.custom && _customEnd.isBefore(_customStart)) {
      setState(() {
        _error = tr('End date must be on or after the start date.', 'Tanggal akhir tidak boleh sebelum tanggal mulai.');
        _status = null;
      });
      return;
    }
    setState(() {
      _exporting = true;
      _error = null;
      _status = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      final (startDate, endDate) = _dateRange();
      final downloaded = await widget.controller.exportCsv(
        startDate: startDate,
        endDate: endDate,
        walletId: _walletId,
        includeTransfers: _includeTransfers,
      );
      final filename = (downloaded.filename ?? '').trim().isNotEmpty
          ? downloaded.filename!.trim()
          : 'finance-export.csv';
      final share = widget.shareFile ?? shareCsvFile;
      final result = await share(downloaded.bytes, filename);
      if (!mounted) {
        return;
      }
      setState(() {
        _exporting = false;
        _status = result.status == ShareResultStatus.dismissed
            ? tr('Share cancelled.', 'Batal dibagikan.')
            : tr('CSV ready ($filename).', 'CSV siap ($filename).');
      });
    } on ApiException catch (e) {
      if (!mounted) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
        return;
      }
      setState(() {
        _exporting = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) {
        messenger.showSnackBar(SnackBar(content: Text(e.toString())));
        return;
      }
      setState(() {
        _exporting = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Export CSV', 'Ekspor CSV'))),
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(JarvisSpacing.screenHorizontal),
          children: [
            Text(
              tr('Download your transactions as a UTF-8 CSV file and share or save it.', 'Simpan atau bagikan transaksi Anda sebagai berkas CSV, yang bisa dibuka di Excel atau Google Sheets.'),
              style: textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
            ),
            FieldLabel(tr('Period', 'Periode')),
            Wrap(
              spacing: JarvisSpacing.buttonGap,
              children: [
                OptionChip(
                  key: const Key('export_period_month'),
                  label: tr('This month', 'Bulan ini'),
                  selected: _period == _ExportPeriod.month,
                  onSelected: () =>
                      setState(() => _period = _ExportPeriod.month),
                ),
                OptionChip(
                  key: const Key('export_period_year'),
                  label: tr('This year', 'Tahun ini'),
                  selected: _period == _ExportPeriod.year,
                  onSelected: () =>
                      setState(() => _period = _ExportPeriod.year),
                ),
                OptionChip(
                  key: const Key('export_period_custom'),
                  label: tr('Custom', 'Pilih tanggal'),
                  selected: _period == _ExportPeriod.custom,
                  onSelected: () =>
                      setState(() => _period = _ExportPeriod.custom),
                ),
                OptionChip(
                  key: const Key('export_period_all'),
                  label: tr('Everything', 'Semua'),
                  selected: _period == _ExportPeriod.all,
                  onSelected: () =>
                      setState(() => _period = _ExportPeriod.all),
                ),
              ],
            ),
            if (_period == _ExportPeriod.custom) ...[
              const SizedBox(height: JarvisSpacing.buttonGap),
              Wrap(
                spacing: JarvisSpacing.buttonGap,
                runSpacing: JarvisSpacing.buttonGap,
                children: [
                  OutlinedButton.icon(
                    key: const Key('export_start_date'),
                    onPressed: _exporting
                        ? null
                        : () => _pickCustomDate(isStart: true),
                    icon: const Icon(LucideIcons.calendar, size: 18),
                    label: Text(tr('From: ${dateParam(_customStart)}', 'Dari: ${dateParam(_customStart)}')),
                  ),
                  OutlinedButton.icon(
                    key: const Key('export_end_date'),
                    onPressed: _exporting
                        ? null
                        : () => _pickCustomDate(isStart: false),
                    icon: const Icon(LucideIcons.calendar, size: 18),
                    label: Text(tr('To: ${dateParam(_customEnd)}', 'Sampai: ${dateParam(_customEnd)}')),
                  ),
                ],
              ),
            ],
            FieldLabel(tr('Wallet', 'Dompet')),
            Wrap(
              spacing: JarvisSpacing.buttonGap,
              children: [
                OptionChip(
                  key: const Key('export_wallet_all'),
                  label: tr('All wallets', 'Semua dompet'),
                  selected: _walletId == null,
                  onSelected: () => setState(() => _walletId = null),
                ),
                for (final wallet in widget.controller.wallets)
                  OptionChip(
                    key: Key('export_wallet_${wallet.id}'),
                    label: wallet.isArchived
                        ? tr('${wallet.name} (archived)', '${wallet.name} (diarsipkan)')
                        : wallet.name,
                    icon: walletIconData(wallet.icon),
                    iconColor: apiColor(wallet.color, tokens.brandAccent),
                    selected: _walletId == wallet.id,
                    onSelected: () => setState(() => _walletId = wallet.id),
                  ),
              ],
            ),
            const SizedBox(height: JarvisSpacing.sectionGap),
            Container(
              decoration: BoxDecoration(
                color: tokens.bgSurface,
                borderRadius: BorderRadius.circular(JarvisRadii.card),
                      ),
              child: SwitchListTile(
                key: const Key('export_include_transfers'),
                title: Text(tr('Include transfers', 'Sertakan transfer')),
                subtitle: Text(
                  tr('Include wallet-to-wallet transfers in the CSV.', 'Transfer antar dompet ikut di CSV.'),
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                value: _includeTransfers,
                onChanged: _exporting
                    ? null
                    : (value) => setState(() => _includeTransfers = value),
              ),
            ),
            ErrorText(_error),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(top: JarvisSpacing.sectionGap),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _status!,
                    key: const Key('export_status'),
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: JarvisSpacing.sectionGap),
            FilledButton.icon(
              key: const Key('export_csv_btn'),
              onPressed: _exporting ? null : _export,
              icon: _exporting
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: tokens.brandOnAccent,
                      ),
                    )
                  : const Icon(LucideIcons.download, size: 18),
              label: Text(_exporting ? tr('Exporting…', 'Menyiapkan…') : tr('Export CSV', 'Ekspor CSV')),
            ),
          ],
        ),
      ),
    );
  }
}
