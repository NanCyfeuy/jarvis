/// Runs [work] alone. A browser tab has no other part of the app.
Future<T> withSessionLock<T>(Future<T> Function() work) => work();
