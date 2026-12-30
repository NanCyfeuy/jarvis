import 'dart:ui';

import 'l10n.dart';

const _paper = Color(0xFFF4F1EA);
const _ink = Color(0xFF111214);
const _blue = Color(0xFF2456E6);
const _white = Color(0xFFFFFFFF);
const _ember = Color(0xFFFF6A3D);

const _letter =
    'M41 17V39.5C41 49.5 34.5 55.5 26 55.5C20.3 55.5 15.8 52.5 13 47.5';
const _eye =
    'M25 23C27.76 23 30 25.24 30 28C30 30.76 27.76 33 25 33'
    'C22.24 33 20 30.76 20 28C20 25.24 22.24 23 25 23Z';
const _wink = 'M51 30C53 26 59 26 61 30';

/// A line of this [width], or a filled shape without one.
typedef FaceShape = ({String path, Color color, double? width});

/// The signs of the app, drawn on 72 units. The icons on the home screen show
/// the same shapes; a test compares them.
enum JarvisFace {
  /// A J that is the nose and smile of a face that winks.
  wink(_paper, [
    (path: _letter, color: _blue, width: 9),
    (path: _eye, color: _ink, width: null),
    (path: _wink, color: _ink, width: 5),
  ]),
  night(_ink, [
    (path: _letter, color: _paper, width: 9),
    (path: _eye, color: _ember, width: null),
    (path: _wink, color: _ember, width: 5),
  ]),

  /// The one without a letter.
  smile(_paper, [
    (path: 'M17 42C21 58 51 58 55 42', color: _blue, width: 9),
    (path: _eye, color: _ink, width: null),
    (path: 'M43 30C45 26 51 26 53 30', color: _ink, width: 5),
  ]),
  bowTie(_blue, [
    (
      path:
          'M30.5 33.2C25.5 28.5 19.5 24.8 13 23C10.6 22.3 9 23.6 9 26V46'
          'C9 48.4 10.6 49.7 13 49C19.5 47.2 25.5 43.5 30.5 38.8Z',
      color: _white,
      width: null,
    ),
    (
      path:
          'M41.5 33.2C46.5 28.5 52.5 24.8 59 23C61.4 22.3 63 23.6 63 26V46'
          'C63 48.4 61.4 49.7 59 49C52.5 47.2 46.5 43.5 41.5 38.8Z',
      color: _white,
      width: null,
    ),
    (
      path:
          'M33.2 29.5H38.8C40 29.5 40.7 30.3 40.5 31.5'
          'C40 34.5 40 37.5 40.5 40.5C40.7 41.7 40 42.5 38.8 42.5H33.2'
          'C32 42.5 31.3 41.7 31.5 40.5C32 37.5 32 34.5 31.5 31.5'
          'C31.3 30.3 32 29.5 33.2 29.5Z',
      color: _white,
      width: null,
    ),
    (path: 'M14.5 36H23M49 36H57.5', color: _blue, width: 2.4),
  ]);

  const JarvisFace(this.ground, this.shapes);

  final Color ground;
  final List<FaceShape> shapes;

  String get label => switch (this) {
    wink => tr('Wink', 'Kedip'),
    night => tr('Wink at night', 'Kedip malam'),
    smile => tr('Smile', 'Senyum'),
    bowTie => tr('Bow tie', 'Dasi kupu-kupu'),
  };

  /// Paints the shapes without the ground, in a square of [side].
  void paint(Canvas canvas, double side) {
    canvas
      ..save()
      ..scale(side / 72);
    for (final (:path, :color, :width) in shapes) {
      final paint = Paint()..color = color;
      if (width != null) {
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round;
      }
      canvas.drawPath(parseFacePath(path), paint);
    }
    canvas.restore();
  }
}

final _step = RegExp(r'([MLHVCZ])([^MLHVCZ]*)');

/// Reads the part of SVG paths that the faces use: M, L, H, V, C and Z.
Path parseFacePath(String text) {
  final path = Path();
  var (x, y) = (0.0, 0.0);
  for (final match in _step.allMatches(text)) {
    final n = [
      for (final number in match[2]!.split(RegExp('[ ,]+')))
        if (number.isNotEmpty) double.parse(number),
    ];
    switch (match[1]) {
      case 'M':
        path.moveTo(x = n[0], y = n[1]);
      case 'L':
        path.lineTo(x = n[0], y = n[1]);
      case 'H':
        path.lineTo(x = n[0], y);
      case 'V':
        path.lineTo(x, y = n[0]);
      case 'C':
        path.cubicTo(n[0], n[1], n[2], n[3], x = n[4], y = n[5]);
      case 'Z':
        path.close();
    }
  }
  return path;
}
