import 'package:flutter/material.dart';

typedef PairButton = ({Key key, String label, VoidCallback? onPressed});

/// Two buttons side by side, the main one at the end.
class ButtonPair extends StatelessWidget {
  const ButtonPair({
    super.key,
    required this.other,
    required this.main,
    this.height = 52,
  });

  final PairButton other;
  final PairButton main;
  final double height;

  @override
  Widget build(BuildContext context) {
    final size = Size.fromHeight(height);
    final textStyle = Theme.of(context).textTheme.titleMedium;
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    Widget label(PairButton button) =>
        Text(button.label, textAlign: TextAlign.center);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Expanded(
            child: OutlinedButton(
              key: other.key,
              onPressed: other.onPressed,
              style: OutlinedButton.styleFrom(
                minimumSize: size,
                padding: padding,
                textStyle: textStyle,
              ),
              child: label(other),
            ),
          ),
          Expanded(
            child: FilledButton(
              key: main.key,
              onPressed: main.onPressed,
              style: FilledButton.styleFrom(
                minimumSize: size,
                padding: padding,
                textStyle: textStyle,
              ),
              child: label(main),
            ),
          ),
        ],
      ),
    );
  }
}
