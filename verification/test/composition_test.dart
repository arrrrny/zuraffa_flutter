// End-to-end composition proof for the Layer 3 facade (issue #42).
//
// Composes the real bridges a Flutter consumer mounts:
//
//   FlutterUncaughtErrorBridge
//     └─ ZuraffaAppRunner (real ZuraffaBootstrap)
//          └─ ZfaScope<AppComposition>
//               └─ WidgetsApp.router (real GoRouter)
//
// and proves the router's redirect guard and NavigatorObserver work cleanly
// on top of that stack. `go_router` lives in this harness's dev dependencies
// only: the facade's Layer 3 boundary never depends on it. The app is built
// from `flutter/widgets.dart` to match the facade's no-Material boundary.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

/// The mutable session the route guard reads.
final class Auth {
  bool signedIn = false;
}

/// What the app composition hands down through `ZfaScope<AppComposition>`.
final class AppComposition {
  AppComposition(this.auth, this.router);

  final Auth auth;
  final GoRouter router;
}

/// Records the navigations the router performs, so the test can prove the
/// observer is wired to the real GoRouter.
final class RecordingObserver extends NavigatorObserver {
  final List<Route<dynamic>> pushed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
    super.didPush(route, previousRoute);
  }
}

GoRouter _buildRouter(Auth auth, RecordingObserver observer) {
  return GoRouter(
    initialLocation: '/secret',
    observers: <NavigatorObserver>[observer],
    redirect: (context, state) {
      final atLogin = state.matchedLocation == '/login';
      if (!auth.signedIn) {
        return atLogin ? null : '/login';
      }
      return atLogin ? '/secret' : null;
    },
    routes: <RouteBase>[
      GoRoute(path: '/login', builder: (_, _) => const Text('login')),
      GoRoute(path: '/secret', builder: (_, _) => const Text('secret')),
    ],
  );
}

void main() {
  testWidgets(
    'composes error bridge + runner + scope + router with guard and observer',
    (tester) async {
      final auth = Auth();
      final observer = RecordingObserver();
      final router = _buildRouter(auth, observer);
      addTearDown(router.dispose);
      final composition = AppComposition(auth, router);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: FlutterUncaughtErrorBridge(
            onFailure: (_) {},
            child: ZuraffaAppRunner(
              bootstrap: () => ZuraffaBootstrap.run(
                descriptors: const <ZorphyEntityDescriptor>[],
                persistence: ZfaPersistenceDescriptor.inMemory(),
              ),
              loading: (_) => const Text('loading'),
              router: (_, _) => ZfaScope<AppComposition>(
                value: composition,
                child: WidgetsApp.router(
                  color: const Color(0xFFFFFFFF),
                  routerConfig: router,
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // The guard redirected the unauthenticated /secret request to /login.
      expect(find.text('login'), findsOneWidget);
      expect(observer.pushed, isNotEmpty);

      // The composition is reachable from inside the routed subtree.
      final context = tester.element(find.text('login'));
      expect(ZfaScope.of<AppComposition>(context), same(composition));

      // Once signed in, the guard lets /secret through and the observer sees
      // the navigation.
      final pushesBefore = observer.pushed.length;
      auth.signedIn = true;
      router.go('/secret');
      await tester.pumpAndSettle();

      expect(find.text('secret'), findsOneWidget);
      expect(observer.pushed.length, greaterThan(pushesBefore));

      // The guard also bounces a signed-in visit to /login back to /secret.
      router.go('/login');
      await tester.pumpAndSettle();
      expect(find.text('secret'), findsOneWidget);

      // Unmounting disposes the runner's bootstrap without an error.
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
