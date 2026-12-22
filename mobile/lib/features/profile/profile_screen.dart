import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../auth/auth_controller.dart';
import 'profile_controller.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.controller,
    required this.authController,
    this.initiallyShowAdvanced = false,
    this.onOpenExternalUrl,
  });

  final ProfileController controller;
  final AuthController authController;
  final bool initiallyShowAdvanced;
  final Future<bool> Function(Uri uri)? onOpenExternalUrl;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with WidgetsBindingObserver {
  static const List<FontFeature> _tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];
  static const List<String> _quickTimezones = <String>[
    'Asia/Jakarta',
    'Asia/Makassar',
    'Asia/Jayapura',
    'UTC',
  ];
  static final RegExp _hhmmPattern = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _timezoneController = TextEditingController(
    text: 'UTC',
  );
  final TextEditingController _quietStartController = TextEditingController(
    text: '22:00',
  );
  final TextEditingController _quietEndController = TextEditingController(
    text: '07:00',
  );
  String _draftLanguage = 'en';
  String _draftProactivity = 'balanced';
  bool _draftQuietEnabled = false;
  bool _personalizationSynced = false;
  bool _personalizationDirty = false;
  String? _personalizationInlineError;
  bool _personalizationSaved = false;
  bool _pendingOAuthReturnRefresh = false;
  late bool _showAdvanced = widget.initiallyShowAdvanced;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_handleControllerChanged);
    _syncPersonalizationFromPreferences(widget.controller.preferences);
    if (!widget.controller.hasLoaded && !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.initiallyShowAdvanced && widget.initiallyShowAdvanced) {
      _showAdvanced = true;
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _personalizationSynced = false;
      _personalizationDirty = false;
      _personalizationInlineError = null;
      _personalizationSaved = false;
      _syncPersonalizationFromPreferences(widget.controller.preferences);
      if (!widget.controller.hasLoaded && !widget.controller.isLoading) {
        widget.controller.load();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_handleControllerChanged);
    _searchController.dispose();
    _timezoneController.dispose();
    _quietStartController.dispose();
    _quietEndController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed && _pendingOAuthReturnRefresh) {
      _pendingOAuthReturnRefresh = false;
      widget.controller.refreshIntegrations(notifyWorkspaceOnChange: true);
    }
  }

  void _handleControllerChanged() {
    if (!_personalizationSynced &&
        !_personalizationDirty &&
        widget.controller.preferences != null) {
      _syncPersonalizationFromPreferences(widget.controller.preferences);
    }
  }

  void _syncPersonalizationFromPreferences(UserPreferences? prefs) {
    if (prefs == null) {
      return;
    }
    _personalizationSynced = true;
    _timezoneController.text = prefs.timezone.isNotEmpty
        ? prefs.timezone
        : 'UTC';
    _draftLanguage = prefs.language == 'id' ? 'id' : 'en';
    _draftProactivity = switch (prefs.proactivityLevel) {
      'quiet' || 'balanced' || 'proactive' => prefs.proactivityLevel,
      _ => 'balanced',
    };
    final qh = prefs.quietHours;
    if (qh != null) {
      _draftQuietEnabled = qh['enabled'] != false;
      final start = qh['start']?.toString().trim();
      final end = qh['end']?.toString().trim();
      _quietStartController.text = (start != null && start.isNotEmpty)
          ? start
          : '22:00';
      _quietEndController.text = (end != null && end.isNotEmpty)
          ? end
          : '07:00';
    } else {
      _draftQuietEnabled = false;
      _quietStartController.text = '22:00';
      _quietEndController.text = '07:00';
    }
  }

  void _markPersonalizationEdited([VoidCallback? apply]) {
    setState(() {
      apply?.call();
      _personalizationDirty = true;
      _personalizationSaved = false;
      _personalizationInlineError = null;
    });
  }

  Future<void> _savePersonalization() async {
    final tz = _timezoneController.text.trim();
    if (tz.isEmpty) {
      setState(() {
        _personalizationSaved = false;
        _personalizationInlineError = 'Timezone is required.';
      });
      return;
    }

    final start = _quietStartController.text.trim();
    final end = _quietEndController.text.trim();
    if (_draftQuietEnabled &&
        (!_hhmmPattern.hasMatch(start) ||
            !_hhmmPattern.hasMatch(end) ||
            start == end)) {
      setState(() {
        _personalizationSaved = false;
        _personalizationInlineError =
            'Use HH:MM (00:00-23:59) with different start and end times.';
      });
      return;
    }

    setState(() {
      _personalizationInlineError = null;
      _personalizationSaved = false;
    });

    final ok = await widget.controller.updatePersonalization(
      timezone: tz,
      language: _draftLanguage,
      proactivityLevel: _draftProactivity,
      quietHoursEnabled: _draftQuietEnabled,
      quietStart: start,
      quietEnd: end,
    );
    if (!mounted) {
      return;
    }
    if (ok) {
      setState(() {
        _personalizationDirty = false;
        _personalizationSaved = true;
        _personalizationInlineError = null;
        _syncPersonalizationFromPreferences(widget.controller.preferences);
      });
    } else {
      setState(() {
        _personalizationSaved = false;
        _personalizationInlineError =
            widget.controller.errorMessage ?? 'Failed to save preferences.';
      });
    }
  }

  String _formatRole(String role) {
    final trimmed = role.trim();
    if (trimmed.isEmpty) {
      return 'Member';
    }
    return trimmed[0].toUpperCase() + trimmed.substring(1);
  }

  String _autonomyLabel(String key) {
    switch (key) {
      case 'create_task':
        return 'Create Task';
      case 'update_task':
        return 'Update Task';
      case 'create_reminder':
        return 'Create Reminder';
      case 'delete_task':
        return 'Delete Task';
      case 'delete_reminder':
        return 'Delete Reminder';
      case 'propose_task_breakdown':
        return 'Task Breakdown';
      case 'save_memory_explicit':
        return 'Save Memory (Explicit)';
      case 'save_memory_implicit':
        return 'Save Memory (Implicit)';
      case 'delete_memory':
        return 'Delete Memory';
      default:
        return key
            .split('_')
            .where((part) => part.isNotEmpty)
            .map((part) => part[0].toUpperCase() + part.substring(1))
            .join(' ');
    }
  }

  List<LlmSlotConfig> _resolvedSlots(List<LlmSlotConfig> raw) {
    final bySlot = <String, LlmSlotConfig>{
      for (final item in raw) item.slot: item,
    };
    final ordered = <LlmSlotConfig>[
      bySlot['smart'] ?? LlmSlotConfig.unconfigured('smart'),
      bySlot['fast'] ?? LlmSlotConfig.unconfigured('fast'),
    ];
    for (final item in raw) {
      if (item.slot != 'smart' && item.slot != 'fast') {
        ordered.add(item);
      }
    }
    return ordered;
  }

  List<String> _resolvedAutonomyKeys(UserPreferences? prefs) {
    final keys = <String>[...ProfileController.defaultAutonomyKeys];
    final extra = prefs?.autonomyRules.keys ?? const Iterable<String>.empty();
    for (final key in extra) {
      if (!keys.contains(key)) {
        keys.add(key);
      }
    }
    return keys;
  }

  String _slotKeyDisplay(LlmSlotConfig slot) {
    if (slot.provider == 'ollama' && !slot.hasApiKey) {
      return 'keyless';
    }
    if (slot.maskedApiKey.isNotEmpty) {
      return slot.maskedApiKey;
    }
    if (slot.hasApiKey) {
      return 'configured';
    }
    return 'not set';
  }

  Future<void> _showMemoryEditorSheet({MemoryItem? initial}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.jarvis.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (_) =>
          _MemoryEditorSheet(controller: widget.controller, initial: initial),
    );
  }

  Future<void> _showLlmSlotEditorSheet(LlmSlotConfig slotConfig) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.jarvis.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (_) => _LlmSlotEditorSheet(
        controller: widget.controller,
        slotConfig: slotConfig,
      ),
    );
  }

  Future<void> _openExternalUri(Uri uri) async {
    var opened = false;
    try {
      if (widget.onOpenExternalUrl != null) {
        opened = await widget.onOpenExternalUrl!(uri);
      } else {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      opened = false;
    }

    if (!opened && mounted) {
      try {
        await Clipboard.setData(ClipboardData(text: uri.toString()));
      } catch (_) {}
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open browser. Link copied to clipboard.',
          ),
        ),
      );
    }
  }

  Future<void> _handleOAuthConnect(String provider) async {
    final info = await widget.controller.startOAuthAuthorize(provider);
    if (info == null || !mounted) {
      return;
    }
    final uri = Uri.tryParse(info.authorizationUrl);
    if (uri == null) {
      return;
    }
    _pendingOAuthReturnRefresh = true;
    await _openExternalUri(uri);
  }

  Future<void> _showDirectIntegrationDialog({
    required IntegrationCatalogItem item,
    required String authType,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _DirectIntegrationDialog(
        controller: widget.controller,
        item: item,
        authType: authType,
      ),
    );
  }

  Future<void> _showAuditLogSheet() async {
    if (widget.controller.auditLogs.isEmpty) {
      widget.controller.loadAuditLogs();
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.jarvis.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (_) => _AuditLogSheet(controller: widget.controller),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.controller,
        widget.authController,
      ]),
      builder: (context, _) {
        final controller = widget.controller;
        final auth = widget.authController;
        final slots = _resolvedSlots(controller.llmSlots);
        final autonomyKeys = _resolvedAutonomyKeys(controller.preferences);

        return SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: tokens.brandAccent,
            onRefresh: controller.load,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                JarvisSpacing.screenHorizontal,
                14,
                JarvisSpacing.screenHorizontal,
                24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(context, tokens, textTheme, auth),
                  if (controller.errorMessage != null) ...[
                    const SizedBox(height: JarvisSpacing.sectionGap),
                    _buildErrorBanner(
                      tokens: tokens,
                      textTheme: textTheme,
                      message: controller.errorMessage!,
                    ),
                  ],
                  if (controller.isLoading && !controller.hasLoaded) ...[
                    const SizedBox(height: 28),
                    Center(
                      child: CircularProgressIndicator(
                        color: tokens.brandAccent,
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 16),
                    _buildMemorySection(tokens, textTheme, controller),
                    const SizedBox(height: 18),
                    _buildPersonalizationSection(tokens, textTheme, controller),
                    const SizedBox(height: 18),
                    _buildConnectedAccountsSection(
                      tokens,
                      textTheme,
                      controller,
                    ),
                    const SizedBox(height: 18),
                    _buildAdvancedSettingsToggle(tokens, textTheme),
                    if (_showAdvanced) ...[
                      const SizedBox(height: 14),
                      _buildLlmSlotsSection(
                        tokens,
                        textTheme,
                        controller,
                        slots,
                      ),
                      const SizedBox(height: 18),
                      _buildAutonomySection(
                        tokens,
                        textTheme,
                        controller,
                        autonomyKeys,
                      ),
                      const SizedBox(height: 14),
                      _buildAuditLogButton(tokens, controller),
                    ],
                    const SizedBox(height: 18),
                    _buildFooterControls(tokens, textTheme, auth),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    JarvisTokens tokens,
    TextTheme textTheme,
    AuthController auth,
  ) {
    final user = auth.currentUser;
    final subtitle = user != null
        ? '${user.email} · ${_formatRole(user.role)}'
        : (auth.serverUrl != null && auth.serverUrl!.isNotEmpty
              ? 'Server: ${auth.serverUrl}'
              : 'Personal memory & preferences');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Profile & Controls',
                style: textTheme.titleLarge,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton(
          key: const Key('profile_theme_toggle_button'),
          onPressed: () {
            widget.authController.toggleThemeMode(Theme.of(context).brightness);
          },
          style: OutlinedButton.styleFrom(
            backgroundColor: tokens.bgSurface,
            foregroundColor: tokens.brandAccent,
            side: BorderSide(color: tokens.borderStrong),
            minimumSize: const Size(0, 38),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: const StadiumBorder(),
            textStyle: textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          child: const Text('Dark / Light'),
        ),
      ],
    );
  }

  Widget _buildErrorBanner({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required String message,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.semanticDangerSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(color: tokens.semanticDangerBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: tokens.semanticDanger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(
                color: tokens.semanticDanger,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMemorySection(
    JarvisTokens tokens,
    TextTheme textTheme,
    ProfileController controller,
  ) {
    final items = controller.filteredMemories;
    final activeCategory = controller.memoryCategoryFilter;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Personal Memory (${controller.activeMemoriesCount} Active)',
                style: textTheme.titleMedium?.copyWith(
                  fontFeatures: _tabularFigures,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              key: const Key('profile_add_memory_button'),
              onPressed: () => _showMemoryEditorSheet(),
              style: TextButton.styleFrom(
                foregroundColor: tokens.brandAccent,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: const Text('+ Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('profile_memory_search_field'),
          controller: _searchController,
          onChanged: controller.setMemorySearchQuery,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Search memories...',
            prefixIcon: Icon(Icons.search, size: 18),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _buildFilterPill(
              key: const Key('profile_memory_filter_all'),
              label: 'All',
              selected: activeCategory == null,
              tokens: tokens,
              textTheme: textTheme,
              onTap: () => controller.setMemoryCategoryFilter(null),
            ),
            _buildFilterPill(
              key: const Key('profile_memory_filter_profile'),
              label: 'Profile',
              selected: activeCategory == 'profile',
              tokens: tokens,
              textTheme: textTheme,
              onTap: () => controller.setMemoryCategoryFilter('profile'),
            ),
            _buildFilterPill(
              key: const Key('profile_memory_filter_persistent'),
              label: 'Persistent',
              selected: activeCategory == 'persistent',
              tokens: tokens,
              textTheme: textTheme,
              onTap: () => controller.setMemoryCategoryFilter('persistent'),
            ),
            _buildFilterPill(
              key: const Key('profile_memory_filter_contextual'),
              label: 'Contextual',
              selected: activeCategory == 'contextual',
              tokens: tokens,
              textTheme: textTheme,
              onTap: () => controller.setMemoryCategoryFilter('contextual'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(JarvisRadii.card),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    controller.memories.isEmpty
                        ? 'No saved memories yet. Tap + Add to store preferences or facts.'
                        : 'No memories match the current filter.',
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) Divider(color: tokens.borderSubtle, height: 1),
                      _buildMemoryRow(tokens, textTheme, controller, items[i]),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildFilterPill({
    required Key key,
    required String label,
    required bool selected,
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(JarvisRadii.pill),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? tokens.brandAccentContainer : tokens.bgSurface,
          borderRadius: BorderRadius.circular(JarvisRadii.pill),
          border: Border.all(
            color: selected ? tokens.brandAccent : tokens.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: textTheme.labelMedium?.copyWith(
            color: selected
                ? tokens.brandOnAccentContainer
                : tokens.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildMemoryRow(
    JarvisTokens tokens,
    TextTheme textTheme,
    ProfileController controller,
    MemoryItem item,
  ) {
    final isBusy = controller.busyMemoryIds.contains(item.id);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.content,
                  style: textTheme.bodyLarge?.copyWith(
                    color: item.isActive
                        ? tokens.textPrimary
                        : tokens.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.tags.isEmpty
                            ? item.category
                            : '${item.category} · ${item.tags.join(', ')}',
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      key: Key('profile_memory_edit_${item.id}'),
                      onPressed: isBusy
                          ? null
                          : () => _showMemoryEditorSheet(initial: item),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      color: tokens.textSecondary,
                      tooltip: 'Edit memory',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      padding: EdgeInsets.zero,
                    ),
                    IconButton(
                      key: Key('profile_memory_delete_${item.id}'),
                      onPressed: isBusy
                          ? null
                          : () => controller.deleteMemory(item.id),
                      icon: const Icon(Icons.delete_outline, size: 16),
                      color: tokens.semanticDanger,
                      tooltip: 'Delete memory',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      padding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            key: Key('profile_memory_switch_${item.id}'),
            value: item.isActive,
            activeTrackColor: tokens.brandAccent,
            activeThumbColor: tokens.brandOnAccent,
            onChanged: isBusy
                ? null
                : (_) => controller.toggleMemoryActive(item),
          ),
        ],
      ),
    );
  }

  Widget _buildLlmSlotsSection(
    JarvisTokens tokens,
    TextTheme textTheme,
    ProfileController controller,
    List<LlmSlotConfig> slots,
  ) {
    final testResult = controller.lastTestResult;
    final isTestingSmart = controller.testingSlot == 'smart';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'AI Model Slots (BYOK Fernet)',
                style: textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              key: const Key('profile_test_smart_button'),
              onPressed: controller.testingSlot != null
                  ? null
                  : () => controller.testLlmSlot('smart'),
              style: TextButton.styleFrom(
                foregroundColor: tokens.semanticSuccess,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: Text(isTestingSmart ? 'Testing...' : 'Test Ping'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(JarvisRadii.card),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Column(
            children: [
              for (var i = 0; i < slots.length; i++) ...[
                if (i > 0) Divider(color: tokens.borderSubtle, height: 1),
                _buildLlmSlotRow(tokens, textTheme, slots[i]),
              ],
            ],
          ),
        ),
        if (testResult != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: testResult.ok
                  ? tokens.semanticSuccessSurface
                  : tokens.semanticDangerSurface,
              borderRadius: BorderRadius.circular(JarvisRadii.banner),
              border: Border.all(
                color: testResult.ok
                    ? tokens.semanticSuccessBorder
                    : tokens.semanticDangerBorder,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  testResult.ok
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                  size: 16,
                  color: testResult.ok
                      ? tokens.semanticSuccess
                      : tokens.semanticDanger,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${testResult.slot} · ${testResult.latencyMs}ms · ${testResult.message}',
                    style: textTheme.bodySmall?.copyWith(
                      color: testResult.ok
                          ? tokens.semanticSuccess
                          : tokens.semanticDanger,
                      fontWeight: FontWeight.w600,
                      fontFeatures: _tabularFigures,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildLlmSlotRow(
    JarvisTokens tokens,
    TextTheme textTheme,
    LlmSlotConfig slot,
  ) {
    final keyDisplay = _slotKeyDisplay(slot);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.vpn_key_outlined, size: 20, color: tokens.brandAccent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${slot.slot} · ${slot.provider} / ${slot.modelName}',
                  style: textTheme.bodyLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  'Key: $keyDisplay · Source: ${slot.source.toUpperCase()}',
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textMuted,
                    fontFeatures: _tabularFigures,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: Key('profile_edit_slot_${slot.slot}'),
            onPressed: () => _showLlmSlotEditorSheet(slot),
            style: OutlinedButton.styleFrom(
              backgroundColor: tokens.bgSurfaceRaised,
              foregroundColor: tokens.textPrimary,
              side: BorderSide(color: tokens.borderStrong),
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(JarvisRadii.button),
              ),
              textStyle: textTheme.labelMedium,
            ),
            child: const Text('Edit'),
          ),
        ],
      ),
    );
  }

  Widget _buildAutonomySection(
    JarvisTokens tokens,
    TextTheme textTheme,
    ProfileController controller,
    List<String> keys,
  ) {
    final rules = controller.preferences?.autonomyRules ?? const <String, int>{};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Autonomy Policy', style: textTheme.titleMedium),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(JarvisRadii.card),
            border: Border.all(color: tokens.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < keys.length; i++) ...[
                if (i > 0) Divider(color: tokens.borderSubtle, height: 1),
                _buildAutonomyRow(
                  tokens: tokens,
                  textTheme: textTheme,
                  controller: controller,
                  actionKey: keys[i],
                  level:
                      rules[keys[i]] ??
                      ProfileController.defaultLevelForAutonomyKey(keys[i]),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAutonomyRow({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required ProfileController controller,
    required String actionKey,
    required int level,
  }) {
    final isBusy = controller.busyAutonomyKeys.contains(actionKey);
    final isAuto = level >= 4;

    return InkWell(
      key: Key('autonomy_rule_$actionKey'),
      onTap: isBusy ? null : () => controller.toggleAutonomyRule(actionKey),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _autonomyLabel(actionKey),
                style: textTheme.bodyLarge,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              isAuto ? 'Level 4 · Auto + Undo' : 'Level $level · Approve',
              style: textTheme.labelMedium?.copyWith(
                color: isAuto ? tokens.semanticSuccess : tokens.semanticDanger,
                fontFeatures: _tabularFigures,
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _integrationIcon(String provider) {
    return switch (provider) {
      'google_calendar' => Icons.calendar_today_outlined,
      'gmail' => Icons.mail_outline,
      'google_drive' => Icons.folder_outlined,
      'notion' => Icons.description_outlined,
      _ => Icons.link_outlined,
    };
  }

  String _authTypeBadgeLabel(String authType) {
    return switch (authType) {
      'oauth2' => 'Google OAuth',
      'ics_url' => 'Read-only ICS',
      'api_token' => 'Token',
      _ => authType,
    };
  }

  Widget _buildConnectedAccountsSection(
    JarvisTokens tokens,
    TextTheme textTheme,
    ProfileController controller,
  ) {
    final sorted = List<IntegrationCatalogItem>.from(controller.integrations)
      ..sort((a, b) {
        if (a.provider == 'google_calendar' && b.provider != 'google_calendar') {
          return -1;
        }
        if (b.provider == 'google_calendar' && a.provider != 'google_calendar') {
          return 1;
        }
        return 0;
      });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Connected Accounts',
                style: textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton.icon(
              key: const Key('connected_accounts_refresh_btn'),
              onPressed: controller.isRefreshingIntegrations
                  ? null
                  : () => controller.refreshIntegrations(
                      notifyWorkspaceOnChange: true,
                    ),
              style: TextButton.styleFrom(
                foregroundColor: tokens.brandAccent,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(
                controller.isRefreshingIntegrations
                    ? 'Refreshing...'
                    : 'Refresh',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          key: const Key('profile_connected_accounts_card'),
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(JarvisRadii.card),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: sorted.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
                  child: Text(
                    'No connected accounts available yet.',
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < sorted.length; i++) ...[
                      if (i > 0) Divider(color: tokens.borderSubtle, height: 1),
                      _buildIntegrationRow(
                        tokens,
                        textTheme,
                        controller,
                        sorted[i],
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildIntegrationRow(
    JarvisTokens tokens,
    TextTheme textTheme,
    ProfileController controller,
    IntegrationCatalogItem item,
  ) {
    final conn = item.connection;
    final isConnected = conn != null && conn.isConnected;
    final needsReauth = conn != null && conn.needsReauth;
    final isBusy = controller.busyIntegrationProviders.contains(item.provider);

    final (statusLabel, statusFg, statusBg, statusBorder) = isConnected
        ? (
            'Connected',
            tokens.semanticSuccess,
            tokens.semanticSuccessSurface,
            tokens.semanticSuccessBorder,
          )
        : needsReauth
        ? (
            'Reconnect needed',
            tokens.semanticWarning,
            tokens.semanticWarningSurface,
            tokens.semanticWarningBorder,
          )
        : (
            'Not connected',
            tokens.textMuted,
            tokens.bgSurfaceRaised,
            tokens.borderSubtle,
          );

    final oauthLabel = needsReauth
        ? 'Reconnect'
        : (item.oauthFamily == 'google' ? 'Connect Google' : 'Connect');

    return Padding(
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                _integrationIcon(item.provider),
                size: 18,
                color: isConnected ? tokens.brandAccent : tokens.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.displayName,
                  style: textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(JarvisRadii.pill),
                  border: Border.all(color: statusBorder),
                ),
                child: Text(
                  statusLabel,
                  style: textTheme.labelSmall?.copyWith(color: statusFg),
                ),
              ),
            ],
          ),
          if (item.description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item.description,
              style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
            ),
          ],
          if (isConnected || needsReauth) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (conn.accountLabel != null &&
                    conn.accountLabel!.trim().isNotEmpty)
                  Text(
                    conn.accountLabel!.trim(),
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.bgSurfaceRaised,
                    borderRadius: BorderRadius.circular(JarvisRadii.pill),
                    border: Border.all(color: tokens.borderStrong),
                  ),
                  child: Text(
                    _authTypeBadgeLabel(conn.authType),
                    style: textTheme.labelSmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (needsReauth &&
              conn.lastError != null &&
              conn.lastError!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.semanticDangerSurface,
                borderRadius: BorderRadius.circular(JarvisRadii.banner),
                border: Border.all(color: tokens.semanticDangerBorder),
              ),
              child: Text(
                conn.lastError!.trim(),
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.semanticDanger,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!isConnected && item.oauthConfigured)
                FilledButton(
                  key: Key('integration_oauth_btn_${item.provider}'),
                  onPressed: isBusy
                      ? null
                      : () => _handleOAuthConnect(item.provider),
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.brandAccent,
                    foregroundColor: tokens.brandOnAccent,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(JarvisRadii.button),
                    ),
                    textStyle: textTheme.labelMedium,
                  ),
                  child: Text(oauthLabel),
                ),
              if (!isConnected &&
                  item.provider == 'google_calendar' &&
                  item.supportsAuthType('ics_url'))
                OutlinedButton(
                  key: const Key('integration_direct_btn_google_calendar'),
                  onPressed: isBusy
                      ? null
                      : () => _showDirectIntegrationDialog(
                          item: item,
                          authType: 'ics_url',
                        ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: tokens.bgSurfaceRaised,
                    foregroundColor: tokens.textPrimary,
                    side: BorderSide(color: tokens.borderStrong),
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(JarvisRadii.button),
                    ),
                    textStyle: textTheme.labelMedium,
                  ),
                  child: const Text('Use Calendar Link (Read-only)'),
                ),
              if (!isConnected &&
                  item.provider == 'notion' &&
                  item.supportsAuthType('api_token'))
                OutlinedButton(
                  key: const Key('integration_direct_btn_notion'),
                  onPressed: isBusy
                      ? null
                      : () => _showDirectIntegrationDialog(
                          item: item,
                          authType: 'api_token',
                        ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: tokens.bgSurfaceRaised,
                    foregroundColor: tokens.textPrimary,
                    side: BorderSide(color: tokens.borderStrong),
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(JarvisRadii.button),
                    ),
                    textStyle: textTheme.labelMedium,
                  ),
                  child: const Text('Use Notion Token'),
                ),
              if (isConnected || needsReauth)
                OutlinedButton(
                  key: Key('integration_disconnect_btn_${item.provider}'),
                  onPressed: isBusy
                      ? null
                      : () => controller.disconnectIntegration(item.provider),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: tokens.semanticDangerSurface,
                    foregroundColor: tokens.semanticDanger,
                    side: BorderSide(color: tokens.semanticDangerBorder),
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(JarvisRadii.button),
                    ),
                    textStyle: textTheme.labelMedium,
                  ),
                  child: const Text('Disconnect'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPersonalizationSection(
    JarvisTokens tokens,
    TextTheme textTheme,
    ProfileController controller,
  ) {
    final isSaving = controller.isSavingPreferences;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Personalization', style: textTheme.titleMedium),
        const SizedBox(height: 8),
        Container(
          key: const Key('profile_personalization_card'),
          padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(JarvisRadii.card),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Timezone', style: textTheme.labelMedium),
              const SizedBox(height: 6),
              TextField(
                key: const Key('pref_timezone_field'),
                controller: _timezoneController,
                enabled: !isSaving,
                onChanged: (_) => _markPersonalizationEdited(),
                decoration: const InputDecoration(
                  hintText: 'Asia/Jakarta or UTC',
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tz in _quickTimezones)
                    ChoiceChip(
                      key: Key('pref_tz_chip_$tz'),
                      label: Text(tz),
                      selected: _timezoneController.text.trim() == tz,
                      onSelected: isSaving
                          ? null
                          : (_) => _markPersonalizationEdited(() {
                              _timezoneController.text = tz;
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Language', style: textTheme.labelMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    key: const Key('pref_language_en'),
                    label: const Text('English'),
                    selected: _draftLanguage == 'en',
                    onSelected: isSaving
                        ? null
                        : (_) => _markPersonalizationEdited(() {
                            _draftLanguage = 'en';
                          }),
                  ),
                  ChoiceChip(
                    key: const Key('pref_language_id'),
                    label: const Text('Bahasa'),
                    selected: _draftLanguage == 'id',
                    onSelected: isSaving
                        ? null
                        : (_) => _markPersonalizationEdited(() {
                            _draftLanguage = 'id';
                          }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Proactivity Level', style: textTheme.labelMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    key: const Key('pref_proactivity_quiet'),
                    label: const Text('Quiet'),
                    selected: _draftProactivity == 'quiet',
                    onSelected: isSaving
                        ? null
                        : (_) => _markPersonalizationEdited(() {
                            _draftProactivity = 'quiet';
                          }),
                  ),
                  ChoiceChip(
                    key: const Key('pref_proactivity_balanced'),
                    label: const Text('Balanced'),
                    selected: _draftProactivity == 'balanced',
                    onSelected: isSaving
                        ? null
                        : (_) => _markPersonalizationEdited(() {
                            _draftProactivity = 'balanced';
                          }),
                  ),
                  ChoiceChip(
                    key: const Key('pref_proactivity_proactive'),
                    label: const Text('Proactive'),
                    selected: _draftProactivity == 'proactive',
                    onSelected: isSaving
                        ? null
                        : (_) => _markPersonalizationEdited(() {
                            _draftProactivity = 'proactive';
                          }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Quiet Hours', style: textTheme.labelMedium),
                        const SizedBox(height: 2),
                        Text(
                          'Pause non-critical insights during rest hours',
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    key: const Key('pref_quiet_hours_switch'),
                    value: _draftQuietEnabled,
                    activeTrackColor: tokens.brandAccent,
                    activeThumbColor: tokens.brandOnAccent,
                    onChanged: isSaving
                        ? null
                        : (value) => _markPersonalizationEdited(() {
                            _draftQuietEnabled = value;
                          }),
                  ),
                ],
              ),
              if (_draftQuietEnabled) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('pref_quiet_start_field'),
                        controller: _quietStartController,
                        enabled: !isSaving,
                        onChanged: (_) => _markPersonalizationEdited(),
                        decoration: const InputDecoration(
                          labelText: 'Start (HH:MM)',
                          hintText: '22:00',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        key: const Key('pref_quiet_end_field'),
                        controller: _quietEndController,
                        enabled: !isSaving,
                        onChanged: (_) => _markPersonalizationEdited(),
                        decoration: const InputDecoration(
                          labelText: 'End (HH:MM)',
                          hintText: '07:00',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (_personalizationInlineError != null) ...[
                const SizedBox(height: 12),
                Container(
                  key: const Key('pref_personalization_error'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.semanticDangerSurface,
                    borderRadius: BorderRadius.circular(JarvisRadii.banner),
                    border: Border.all(color: tokens.semanticDangerBorder),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 16,
                        color: tokens.semanticDanger,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _personalizationInlineError!,
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.semanticDanger,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_personalizationSaved) ...[
                const SizedBox(height: 10),
                Row(
                  key: const Key('pref_personalization_saved_badge'),
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      size: 16,
                      color: tokens.brandAccent,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Saved',
                      style: textTheme.labelMedium?.copyWith(
                        color: tokens.brandAccent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              FilledButton(
                key: const Key('pref_save_personalization_button'),
                onPressed: isSaving ? null : _savePersonalization,
                child: Text(isSaving ? 'Saving...' : 'Save Personalization'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAdvancedSettingsToggle(
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    return Material(
      color: tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const Key('profile_advanced_settings_toggle'),
        onTap: () => setState(() => _showAdvanced = !_showAdvanced),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.tune_outlined, size: 20, color: tokens.brandAccent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Advanced Settings',
                      style: textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'AI models, autonomy rules & audit log',
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                _showAdvanced ? Icons.expand_less : Icons.expand_more,
                color: tokens.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAuditLogButton(
    JarvisTokens tokens,
    ProfileController controller,
  ) {
    return OutlinedButton(
      key: const Key('profile_audit_log_button'),
      onPressed: _showAuditLogSheet,
      style: OutlinedButton.styleFrom(
        backgroundColor: tokens.bgSurface,
        foregroundColor: tokens.textPrimary,
        side: BorderSide(color: tokens.borderStrong),
        minimumSize: const Size(double.infinity, JarvisSpacing.minTouchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      child: Text(
        'Audit Log (${controller.auditLogsTotal})',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontFeatures: _tabularFigures),
      ),
    );
  }

  Widget _buildFooterControls(
    JarvisTokens tokens,
    TextTheme textTheme,
    AuthController auth,
  ) {
    final serverUrl = auth.serverUrl;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton(
          key: const Key('profile_sign_out_button'),
          onPressed: auth.logout,
          style: OutlinedButton.styleFrom(
            backgroundColor: tokens.semanticDangerSurface,
            foregroundColor: tokens.semanticDanger,
            side: BorderSide(color: tokens.semanticDangerBorder),
            minimumSize: const Size(
              double.infinity,
              JarvisSpacing.minTouchTarget,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: const Text(
            'Sign Out',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (serverUrl != null && serverUrl.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            serverUrl,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }
}

class _MemoryEditorSheet extends StatefulWidget {
  const _MemoryEditorSheet({required this.controller, this.initial});

  final ProfileController controller;
  final MemoryItem? initial;

  @override
  State<_MemoryEditorSheet> createState() => _MemoryEditorSheetState();
}

class _MemoryEditorSheetState extends State<_MemoryEditorSheet> {
  static const List<String> _categories = <String>[
    'profile',
    'persistent',
    'contextual',
  ];

  late final TextEditingController _contentController;
  late final TextEditingController _tagsController;
  late String _category;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _contentController = TextEditingController(
      text: widget.initial?.content ?? '',
    );
    _tagsController = TextEditingController(
      text: widget.initial?.tags.join(', ') ?? '',
    );
    final initialCategory = widget.initial?.category;
    _category = _categories.contains(initialCategory)
        ? initialCategory!
        : 'profile';
  }

  @override
  void dispose() {
    _contentController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) {
      return;
    }
    setState(() => _saving = true);
    final tags = _tagsController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final bool ok;
    if (widget.initial == null) {
      ok = await widget.controller.createMemory(
        category: _category,
        content: _contentController.text,
        tags: tags,
      );
    } else {
      ok = await widget.controller.updateMemory(
        widget.initial!.id,
        category: _category,
        content: _contentController.text,
        tags: tags,
      );
    }

    if (!mounted) {
      return;
    }
    setState(() => _saving = false);
    if (ok) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isEdit = widget.initial != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isEdit ? 'Edit Personal Memory' : 'Add Personal Memory',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final cat in _categories)
                  ChoiceChip(
                    label: Text(cat),
                    selected: _category == cat,
                    selectedColor: tokens.brandAccentContainer,
                    onSelected: (_) => setState(() => _category = cat),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('memory_content_field'),
              controller: _contentController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Memory content',
                hintText: 'e.g. Prefers concise bullet replies in ID/EN',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tagsController,
              decoration: const InputDecoration(
                labelText: 'Tags (comma-separated, optional)',
                hintText: 'style, schedule',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('memory_submit_button'),
              onPressed: _saving ? null : _submit,
              child: Text(isEdit ? 'Save Changes' : 'Save Memory'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LlmSlotEditorSheet extends StatefulWidget {
  const _LlmSlotEditorSheet({
    required this.controller,
    required this.slotConfig,
  });

  final ProfileController controller;
  final LlmSlotConfig slotConfig;

  @override
  State<_LlmSlotEditorSheet> createState() => _LlmSlotEditorSheetState();
}

class _LlmSlotEditorSheetState extends State<_LlmSlotEditorSheet> {
  static const List<String> _providers = <String>[
    'gemini',
    'openai',
    'anthropic',
    'openrouter',
    'ollama',
  ];

  late final TextEditingController _modelController;
  late final TextEditingController _baseUrlController;
  late final TextEditingController _apiKeyController;
  late String _provider;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.slotConfig;
    _provider = _providers.contains(cfg.provider) ? cfg.provider : 'gemini';
    _modelController = TextEditingController(
      text: cfg.source == 'unconfigured' ? '' : cfg.modelName,
    );
    _baseUrlController = TextEditingController(text: cfg.baseUrl ?? '');
    _apiKeyController = TextEditingController();
  }

  @override
  void dispose() {
    _modelController.dispose();
    _baseUrlController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    setState(() => _saving = true);
    final ok = await widget.controller.saveLlmSlot(
      slot: widget.slotConfig.slot,
      provider: _provider,
      modelName: _modelController.text,
      baseUrl: _baseUrlController.text,
      apiKey: _apiKeyController.text,
    );
    if (!mounted) {
      return;
    }
    setState(() => _saving = false);
    if (ok) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _testConnection() async {
    await widget.controller.testLlmSlot(widget.slotConfig.slot);
  }

  Future<void> _revertToEnv() async {
    if (_saving) {
      return;
    }
    setState(() => _saving = true);
    final ok = await widget.controller.resetLlmSlot(widget.slotConfig.slot);
    if (!mounted) {
      return;
    }
    setState(() => _saving = false);
    if (ok) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final cfg = widget.slotConfig;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Configure ${cfg.slot.toUpperCase()} Slot',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final provider in _providers)
                  ChoiceChip(
                    label: Text(provider),
                    selected: _provider == provider,
                    selectedColor: tokens.brandAccentContainer,
                    onSelected: (_) => setState(() => _provider = provider),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('llm_model_field'),
              controller: _modelController,
              decoration: const InputDecoration(
                labelText: 'Model Name',
                hintText: 'e.g. gemini-3.5-flash-lite',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('llm_base_url_field'),
              controller: _baseUrlController,
              decoration: const InputDecoration(
                labelText: 'Base URL (optional)',
                hintText: 'e.g. http://localhost:11434/v1',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('llm_api_key_field'),
              controller: _apiKeyController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'API Key',
                hintText: cfg.hasApiKey
                    ? 'Leave blank to keep ${cfg.maskedApiKey}'
                    : (_provider == 'ollama'
                          ? 'Optional for local Ollama'
                          : 'Enter provider API key'),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('llm_save_button'),
              onPressed: _saving ? null : _save,
              child: const Text('Save Slot'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('llm_test_button'),
              onPressed: _saving ? null : _testConnection,
              child: const Text('Test Connection'),
            ),
            if (cfg.source == 'db') ...[
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('llm_delete_button'),
                onPressed: _saving ? null : _revertToEnv,
                style: OutlinedButton.styleFrom(
                  backgroundColor: tokens.semanticDangerSurface,
                  foregroundColor: tokens.semanticDanger,
                  side: BorderSide(color: tokens.semanticDangerBorder),
                ),
                child: const Text('Revert to .env'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AuditLogSheet extends StatelessWidget {
  const _AuditLogSheet({required this.controller});

  final ProfileController controller;

  static const List<FontFeature> _tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  String _formatTimestamp(DateTime dt) {
    final local = dt.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hh:$mm';
  }

  Color _statusColor(JarvisTokens tokens, String status) {
    switch (status) {
      case 'executed':
      case 'approved':
        return tokens.semanticSuccess;
      case 'rejected':
      case 'failed':
        return tokens.semanticDanger;
      default:
        return tokens.semanticWarning;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final logs = controller.auditLogs;

        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Audit Log (${controller.auditLogsTotal})',
                        style: textTheme.titleMedium?.copyWith(
                          fontFeatures: _tabularFigures,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: controller.loadAuditLogs,
                      icon: const Icon(Icons.refresh, size: 20),
                      tooltip: 'Refresh audit log',
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, size: 20),
                      tooltip: 'Close',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (logs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      'No audit entries recorded yet.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: logs.length,
                      separatorBuilder: (_, _) =>
                          Divider(color: tokens.borderSubtle, height: 1),
                      itemBuilder: (context, index) {
                        final entry = logs[index];
                        final statusColor = _statusColor(tokens, entry.status);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.actionType,
                                      style: textTheme.bodyLarge,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${entry.actor} · ${entry.targetType}',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: tokens.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    entry.status,
                                    style: textTheme.labelMedium?.copyWith(
                                      color: statusColor,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _formatTimestamp(entry.createdAt),
                                    style: textTheme.bodySmall?.copyWith(
                                      color: tokens.textMuted,
                                      fontFeatures: _tabularFigures,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DirectIntegrationDialog extends StatefulWidget {
  const _DirectIntegrationDialog({
    required this.controller,
    required this.item,
    required this.authType,
  });

  final ProfileController controller;
  final IntegrationCatalogItem item;
  final String authType;

  @override
  State<_DirectIntegrationDialog> createState() =>
      _DirectIntegrationDialogState();
}

class _DirectIntegrationDialogState extends State<_DirectIntegrationDialog> {
  final TextEditingController _credentialController = TextEditingController();
  final TextEditingController _labelController = TextEditingController();
  String? _validationError;
  bool _submitting = false;

  bool get _isIcsUrl => widget.authType == 'ics_url';

  @override
  void dispose() {
    _credentialController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final credential = _credentialController.text.trim();
    if (credential.isEmpty) {
      setState(() {
        _validationError = _isIcsUrl
            ? 'Please enter a calendar URL.'
            : 'Please enter a token.';
      });
      return;
    }

    if (_isIcsUrl) {
      final uri = Uri.tryParse(credential);
      final validScheme =
          uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
      if (!validScheme || uri.host.isEmpty) {
        setState(() {
          _validationError = 'URL must start with http:// or https://';
        });
        return;
      }
    }

    setState(() {
      _validationError = null;
      _submitting = true;
    });

    final ok = await widget.controller.connectDirectIntegration(
      provider: widget.item.provider,
      authType: widget.authType,
      credential: credential,
      accountLabel: _labelController.text.trim().isEmpty
          ? null
          : _labelController.text.trim(),
    );

    if (!mounted) {
      return;
    }
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
        _validationError =
            widget.controller.errorMessage ?? 'Failed to connect.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      backgroundColor: tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      title: Text(
        _isIcsUrl ? 'Connect Calendar Link' : 'Connect ${widget.item.displayName}',
        style: textTheme.titleMedium,
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _isIcsUrl
                    ? 'Paste your secret iCal (.ics) address for read-only calendar sync.'
                    : 'Paste your integration token to connect.',
                style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('integration_direct_credential_input'),
                controller: _credentialController,
                enabled: !_submitting,
                obscureText: !_isIcsUrl,
                keyboardType: _isIcsUrl
                    ? TextInputType.url
                    : TextInputType.visiblePassword,
                decoration: InputDecoration(
                  labelText: _isIcsUrl ? 'Calendar ICS URL' : 'API Token',
                  hintText: _isIcsUrl
                      ? 'https://calendar.google.com/calendar/ical/...'
                      : 'secret_...',
                  errorText: _validationError,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('integration_direct_label_input'),
                controller: _labelController,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Account Label (optional)',
                  hintText: 'Personal Calendar',
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('integration_direct_submit_btn'),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Connecting...' : 'Save'),
        ),
      ],
    );
  }
}
