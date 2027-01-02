import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';

/// Such as `4 moves · 5 min`.
String formatMoves(List<WorkoutMove> moves) {
  final seconds = moves.fold(
    0,
    (sum, move) => sum + move.seconds * (move.perSide ? 2 : 1),
  );
  final count = moves.length;
  final minutes = (seconds / 60).round().clamp(1, 120);
  return tr(
    '$count ${count == 1 ? 'move' : 'moves'} · $minutes min',
    '$count gerakan · $minutes mnt',
  );
}

WorkoutMove _move(
  String en,
  String id, {
  int seconds = 30,
  bool perSide = false,
}) => WorkoutMove(name: tr(en, id), seconds: seconds, perSide: perSide);

/// A ready warm-up, which moves, and cool-down, which is held, for a workout
/// that trains [muscles].
({List<WorkoutMove> warmUp, List<WorkoutMove> coolDown}) readyMoves(
  Iterable<Muscle> muscles,
) {
  const upperBody = {Muscle.chest, Muscle.back, Muscle.shoulders, Muscle.arms};
  final hasUpper = muscles.any(upperBody.contains);
  final hasLower = muscles.contains(Muscle.legs);
  final circles = _move('Arm circles', 'Putar lengan');
  final rolls = _move('Shoulder rolls', 'Putar bahu');
  final wall = _move('Wall push-ups', 'Push-up di dinding', seconds: 40);
  final march = _move('March on the spot', 'Jalan di tempat', seconds: 60);
  final swings = _move('Leg swings', 'Ayun kaki', perSide: true);
  final squats = _move('Squats without weight', 'Squat tanpa beban', seconds: 40);
  final hips = _move('Hip circles', 'Putar pinggul');
  final chest = _move('Chest stretch', 'Regangkan dada');
  final shoulders = _move(
    'Shoulder stretch',
    'Regangkan bahu',
    perSide: true,
  );
  final back = _move('Upper back stretch', 'Regangkan punggung atas');
  final front = _move(
    'Front thigh stretch',
    'Regangkan paha depan',
    perSide: true,
  );
  final rear = _move('Back thigh stretch', 'Regangkan paha belakang', seconds: 40);
  final calf = _move('Calf stretch', 'Regangkan betis', perSide: true);
  final hip = _move('Hip stretch', 'Regangkan pinggul', perSide: true);
  if (hasUpper && !hasLower && !muscles.contains(Muscle.fullBody)) {
    return (warmUp: [circles, rolls, wall], coolDown: [chest, shoulders, back]);
  }
  if (hasLower && !hasUpper && !muscles.contains(Muscle.fullBody)) {
    return (
      warmUp: [march, swings, squats, hips],
      coolDown: [front, rear, calf, hip],
    );
  }
  return (
    warmUp: [march, circles, squats, wall],
    coolDown: [chest, back, front, rear],
  );
}
