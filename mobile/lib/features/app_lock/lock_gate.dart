import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import 'app_lock.dart';
import 'lock_screen.dart';

/// Stands before all pages of the app. They stay as they are behind it, and what
/// a notification or a widget opens meanwhile is there after unlocking.
class LockGate extends StatelessWidget {
  const LockGate({
    super.key,
    required this.lock,
    required this.authController,
    required this.navigatorKey,
    required this.child,
  });

  final AppLock lock;
  final AuthController authController;

  /// Of the sheets above the lock.
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  /// Whether the gate shows. Before the sign-in there is nothing to hide, and
  /// the password opens more than this lock does.
  static bool isShut(AppLock lock, AuthController auth) =>
      lock.isClosed && auth.phase != AuthPhase.unauthenticated;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([lock, authController]),
    builder: (context, child) {
      final isShut = LockGate.isShut(lock, authController);
      return Stack(
        fit: StackFit.expand,
        children: [
          // No page can take the keyboard while it is hidden.
          ExcludeFocus(
            excluding: isShut,
            child: Offstage(offstage: isShut, child: child),
          ),
          if (isShut && !lock.isLocked)
            ColoredBox(
              color: context.jarvis.bgCanvas,
              child: Center(child: JarvisMark(face: authController.face)),
            )
          else if (isShut)
            // Messages of the pages behind it do not show here.
            ScaffoldMessenger(
              child: HeroControllerScope.none(
                child: Navigator(
                  key: navigatorKey,
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => ListenableBuilder(
                      listenable: lock,
                      builder: (_, _) => LockScreen(
                        lock: lock,
                        authController: authController,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
    child: child,
  );
}
