import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// Title of a page that is reached from the main menu.
class PageTitle extends StatelessWidget {
  const PageTitle(
    this.title, {
    super.key,
    this.subtitle,
    this.actions = const <Widget>[],
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final subtitle = this.subtitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title, style: textTheme.headlineSmall),
                  ),
                  if (subtitle != null)
                    Text(subtitle, style: textTheme.bodySmall),
                ],
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

/// Page above the main menu, with a way back and an optional main button.
class SubPage extends StatelessWidget {
  const SubPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const <Widget>[],
    this.button,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  /// Stays below the scrolling [children].
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final button = this.button;
    return Scaffold(
      appBar: SubPageBar(title: title, actions: actions),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  for (final (index, child) in children.indexed) ...[
                    if (index > 0)
                      const SizedBox(height: JarvisSpacing.sectionGap),
                    child,
                  ],
                ],
              ),
            ),
            if (button != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: button,
              ),
          ],
        ),
      ),
    );
  }
}

class SubPageBar extends StatelessWidget implements PreferredSizeWidget {
  const SubPageBar({
    super.key,
    required this.title,
    this.actions = const <Widget>[],
  });

  final String title;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      leading: IconButton(
        tooltip: tr('Back', 'Kembali'),
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(LucideIcons.arrowLeft),
      ),
      titleSpacing: 0,
      title: Text(title),
      actions: actions,
    );
  }
}

/// The one main button at the end of a page.
class MainButton extends StatelessWidget {
  const MainButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isBusy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: isBusy ? null : onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: const StadiumBorder(),
        textStyle: Theme.of(context).textTheme.titleMedium,
      ),
      child: isBusy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : Text(label),
    );
  }
}

/// Group of rows with lines between them.
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    this.title,
    this.trailing,
    required this.children,
    this.dividerIndent = 0,
  });

  final String? title;

  /// Stands opposite the title: a count, or a link.
  final Widget? trailing;
  final List<Widget> children;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    final title = this.title;
    return Material(
      color: context.jarvis.bgSurface,
      borderRadius: BorderRadius.circular(JarvisRadii.card),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 36),
                  alignment: AlignmentDirectional.centerStart,
                  child: SizedBox(
                    width: double.infinity,
                    // Very large text moves the trailing part to its own line.
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        ?trailing,
                      ],
                    ),
                  ),
                ),
              ),
            for (final (index, child) in children.indexed) ...[
              if (index > 0)
                Divider(indent: 16 + dividerIndent, endIndent: 16),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

/// One line of an [AppCard].
class AppRow extends StatelessWidget {
  const AppRow({
    super.key,
    this.leading,
    required this.title,
    this.titleStyle,
    this.subtitle,
    this.subtitleWidget,
    this.trailing,
    this.keepsTrailing = false,
    this.onTap,
    this.minHeight = 56,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    this.leadingGap = 14,
  });

  final Widget? leading;
  final String title;
  final TextStyle? titleStyle;
  final String? subtitle;
  final Widget? subtitleWidget;
  final Widget? trailing;

  /// Very large text moves [trailing] below the title, unless this is set, as
  /// for a control that does not grow with the text.
  final bool keepsTrailing;
  final VoidCallback? onTap;
  final double minHeight;
  final EdgeInsets padding;
  final double leadingGap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final leading = this.leading;
    final trailing = this.trailing;
    final subtitle = this.subtitle;
    final isBelow =
        trailing != null &&
        !keepsTrailing &&
        MediaQuery.textScalerOf(context).scale(10) > 15;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            if (leading != null) ...[leading, SizedBox(width: leadingGap)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyLarge?.merge(titleStyle),
                  ),
                  if (subtitle != null && subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall,
                    ),
                  ?subtitleWidget,
                  if (isBelow)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: trailing,
                    ),
                ],
              ),
            ),
            if (trailing != null && !isBelow) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.5,
                ),
                child: trailing,
              ),
            ],
          ],
        ),
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

/// A row that shows a value and opens something to change it.
class ValueRow extends StatelessWidget {
  const ValueRow({
    super.key,
    this.icon,
    required this.label,
    this.value = '',
    this.valueColor,
    this.valueWidget,
    this.onTap,
    this.onClear,
  });

  final IconData? icon;
  final String label;
  final String value;
  final Color? valueColor;
  final Widget? valueWidget;
  final VoidCallback? onTap;

  /// Offers to empty the value.
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final icon = this.icon;
    return AppRow(
      minHeight: 52,
      padding: EdgeInsets.fromLTRB(16, 2, onClear == null ? 16 : 2, 2),
      leading: icon == null
          ? null
          : Icon(icon, size: 22, color: tokens.textPrimary),
      title: label,
      onTap: onTap,
      trailing: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.5,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: valueWidget ?? MutedText(value, color: valueColor)),
            if (onClear != null)
              IconButton(
                tooltip: '${tr('Clear', 'Kosongkan')} $label',
                onPressed: onClear,
                icon: const Icon(LucideIcons.x, size: 18),
              )
            else if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(
                LucideIcons.chevronRight,
                size: 18,
                color: tokens.textSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class MutedText extends StatelessWidget {
  const MutedText(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    textAlign: TextAlign.end,
    style: Theme.of(context).textTheme.bodySmall?.copyWith(
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

/// Round icon in the colour of what it stands for.
class IconBubble extends StatelessWidget {
  const IconBubble(this.icon, this.hue, {super.key, this.size = 40});

  final IconData icon;
  final JarvisHue hue;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: hue.background(context),
      shape: BoxShape.circle,
    ),
    child: Icon(icon, size: size / 2, color: hue.foreground(context)),
  );
}

/// Short label in the colour of what it stands for, such as a course.
class HueTag extends StatelessWidget {
  const HueTag(this.text, this.hue, {super.key});

  final String text;
  final JarvisHue hue;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
    decoration: BoxDecoration(
      color: hue.background(context),
      borderRadius: BorderRadius.circular(JarvisRadii.badge),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(
        context,
      ).textTheme.labelMedium?.copyWith(color: hue.foreground(context)),
    ),
  );
}

enum CircleFill { empty, half, full }

/// Round mark: open, half done, or done.
class CircleMark extends StatelessWidget {
  const CircleMark(this.fill, {super.key, this.size = 22});

  final CircleFill fill;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final isOpen = fill == CircleFill.empty;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: fill == CircleFill.full ? tokens.brandAccent : null,
        gradient: fill == CircleFill.half
            ? LinearGradient(
                colors: [tokens.brandAccent, Colors.transparent],
                stops: const [0.5, 0.5],
              )
            : null,
        border: Border.all(
          color: isOpen ? tokens.borderStrong : tokens.brandAccent,
          width: 2,
        ),
      ),
      child: fill == CircleFill.full
          ? Icon(
              LucideIcons.check,
              size: size * 0.62,
              color: tokens.brandOnAccent,
              fontWeight: FontWeight.w700,
            )
          : null,
    );
  }
}

/// [CircleMark] with a comfortable area to touch.
class CircleButton extends StatelessWidget {
  const CircleButton({
    super.key,
    required this.fill,
    required this.label,
    required this.onPressed,
    this.size = 22,
  });

  final CircleFill fill;

  /// Tells what is marked, for a screen reader.
  final String label;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    checked: fill == CircleFill.full,
    child: InkResponse(
      onTap: onPressed,
      radius: 24,
      child: SizedBox.square(
        dimension: JarvisSpacing.minTouchTarget,
        child: Center(child: CircleMark(fill, size: size)),
      ),
    ),
  );
}

/// Choice in a group of choices.
class ChoicePill extends StatelessWidget {
  const ChoicePill({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: isSelected ? tokens.brandAccentContainer : Colors.transparent,
        shape: StadiumBorder(
          side: isSelected
              ? BorderSide.none
              : BorderSide(color: tokens.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: isSelected ? tokens.brandOnAccentContainer : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pill that shows a choice and opens the page to change it.
class MenuPill extends StatelessWidget {
  const MenuPill({
    super.key,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  final String label;

  /// Whether the choice hides something.
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final color = isActive ? tokens.brandOnAccentContainer : tokens.textPrimary;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: JarvisSpacing.minTouchTarget,
          ),
          child: Center(
            widthFactor: 1,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: isActive ? tokens.brandAccentContainer : null,
                shape: StadiumBorder(
                  side: isActive
                      ? BorderSide.none
                      : BorderSide(color: tokens.borderStrong),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: Theme.of(
                        context,
                      ).textTheme.labelLarge?.copyWith(color: color),
                    ),
                    const SizedBox(width: 4),
                    Icon(LucideIcons.chevronDown, size: 16, color: color),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Parts of one page, side by side under its title.
class PageTabs extends StatelessWidget {
  const PageTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelect,
  });

  final List<({Key key, String label})> tabs;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          for (final (index, tab) in tabs.indexed)
            Semantics(
              button: true,
              selected: index == selected,
              child: InkWell(
                key: tab.key,
                onTap: () => onSelect(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: JarvisSpacing.minTouchTarget,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          width: 2,
                          color: index == selected
                              ? tokens.brandAccent
                              : Colors.transparent,
                        ),
                      ),
                    ),
                    child: Text(
                      tab.label,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontSize: 15,
                        color: index == selected
                            ? tokens.brandAccent
                            : tokens.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One choice out of a few, over the whole width.
class SegmentBar extends StatelessWidget {
  const SegmentBar({
    super.key,
    required this.segments,
    required this.selected,
    required this.onSelect,
  });

  final List<({Key key, String label})> segments;

  /// None when it is not one of [segments].
  final int selected;
  final ValueChanged<int>? onSelect;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final onSelect = this.onSelect;
    return Material(
      color: tokens.bgSurface,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (index, segment) in segments.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: index == selected,
                  child: Material(
                    color: index == selected
                        ? tokens.brandAccentContainer
                        : Colors.transparent,
                    shape: const StadiumBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: segment.key,
                      onTap: onSelect == null ? null : () => onSelect(index),
                      child: Container(
                        height: JarvisSpacing.minTouchTarget,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            segment.label,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: index == selected
                                      ? tokens.brandOnAccentContainer
                                      : tokens.textSecondary,
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Text field that fills an [AppCard].
class CardField extends StatelessWidget {
  const CardField({
    super.key,
    required this.controller,
    this.hint,
    this.maxLength,
    this.maxLines = 1,
    this.fontSize,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String? hint;
  final int? maxLength;

  /// Null grows with the text.
  final int? maxLines;
  final double? fontSize;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: TextField(
      controller: controller,
      autofocus: autofocus,
      maxLength: maxLength,
      maxLines: maxLines,
      textCapitalization: TextCapitalization.sentences,
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
        fontSize: fontSize,
      ),
      decoration: InputDecoration(
        hintText: hint,
        filled: false,
        counterText: '',
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
      onChanged: onChanged,
      onSubmitted: onSubmitted,
    ),
  );
}

/// Last line of a list: writes the next item.
class AddField extends StatelessWidget {
  const AddField({
    super.key,
    this.fieldKey,
    this.buttonKey,
    required this.controller,
    required this.hint,
    required this.onAdd,
    this.isFilled = false,
  });

  final Key? fieldKey;
  final Key? buttonKey;
  final TextEditingController controller;
  final String hint;
  final VoidCallback onAdd;

  /// Whether the button has the main colour.
  final bool isFilled;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            key: fieldKey,
            controller: controller,
            maxLength: 255,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              hintText: hint,
              filled: false,
              counterText: '',
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            // Keeps the keyboard for the next item.
            onEditingComplete: () {},
            onSubmitted: (_) => onAdd(),
          ),
        ),
        if (isFilled)
          IconButton.filled(
            key: buttonKey,
            tooltip: tr('Add', 'Tambah'),
            onPressed: onAdd,
            icon: const Icon(LucideIcons.plus),
          )
        else
          IconButton(
            key: buttonKey,
            tooltip: tr('Add', 'Tambah'),
            onPressed: onAdd,
            icon: Icon(LucideIcons.plus, color: context.jarvis.brandAccent),
          ),
      ],
    ),
  );
}

/// Card that asks for something the app needs, or tells what went wrong.
class NoticeCard extends StatelessWidget {
  const NoticeCard({
    super.key,
    required this.icon,
    required this.hue,
    required this.title,
    this.subtitle,
    this.action,
    this.onAction,
    this.actionKey,
  });

  final IconData icon;
  final JarvisHue hue;
  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final action = this.action;
    return AppCard(
      children: [
        AppRow(
          leading: IconBubble(icon, hue, size: 36),
          title: title,
          subtitle: subtitle,
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          trailing: action == null
              ? null
              : TextButton(
                  key: actionKey,
                  onPressed: onAction,
                  child: Text(action),
                ),
        ),
      ],
    );
  }
}

/// Text of a card or a page that has nothing to show.
class EmptyText extends StatelessWidget {
  const EmptyText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}
