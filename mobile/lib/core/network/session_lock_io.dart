import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

const _name = 'jarvis_session';

/// A holder that does not answer for this long was closed with its screen.
const _patience = Duration(seconds: 5);

/// Runs [work] while no other part of this process does the same: the app, the
/// voice panel and the background job each have a Dart isolate of their own but
/// share one session, whose refresh token works only once.
Future<T> withSessionLock<T>(Future<T> Function() work) async {
  final door = ReceivePort();
  final waiting = <SendPort>[];
  // Only one port in the process can have the name.
  while (!IsolateNameServer.registerPortWithName(door.sendPort, _name)) {
    final holder = IsolateNameServer.lookupPortByName(_name);
    if (holder != null) {
      await _waitFor(holder);
    }
  }
  door.listen((message) {
    final other = message as SendPort;
    waiting.add(other);
    other.send(false);
  });
  try {
    return await work();
  } finally {
    IsolateNameServer.removePortNameMapping(_name);
    for (final other in waiting) {
      other.send(true);
    }
    door.close();
  }
}

/// Ends when the lock may be free: [holder] answers `false` while it works and
/// `true` once it is done.
Future<void> _waitFor(SendPort holder) async {
  final answers = ReceivePort();
  final isAlive = Completer<void>();
  final isDone = Completer<void>();
  answers.listen((message) {
    if (!isAlive.isCompleted) {
      isAlive.complete();
    }
    if (message == true && !isDone.isCompleted) {
      isDone.complete();
    }
  });
  Future<bool> happens(Completer<void> event, Duration time) =>
      event.future.then((_) => true).timeout(time, onTimeout: () => false);
  bool hasLock() => IsolateNameServer.lookupPortByName(_name) == holder;

  holder.send(answers.sendPort);
  try {
    if (await happens(isAlive, const Duration(milliseconds: 300))) {
      await happens(isDone, _patience);
    } else if (hasLock() && !await happens(isAlive, _patience) && hasLock()) {
      IsolateNameServer.removePortNameMapping(_name);
    }
  } finally {
    answers.close();
  }
}
