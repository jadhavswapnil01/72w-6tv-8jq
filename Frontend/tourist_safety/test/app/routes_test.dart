import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/auth_state.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/router.dart';

void main() {
  group('Routes.isKnown', () {
    const known = [
      '/home', '/map', '/groups', '/groups/g-1', '/groups/g-1/live/sess-9', '/chat', '/chat/c-1',
      '/assistant', '/sos', '/sos/mesh', '/sos/mesh/0a0b0c0d', '/alerts/42', '/models', '/settings',
      '/settings/storage', '/settings/safety', '/settings/permissions', '/profile', '/medical',
      '/welcome', '/login', '/register', '/trip', '/trip/import', '/zones/7', '/arrival/4', '/guides/4', '/guides/4/places/12',
    ];
    for (final path in known) {
      test('accepts $path', () => expect(Routes.isKnown(path), isTrue));
    }
    const unknown = ['', '/', '/splash', '/nope', '/groups/', '/groups/a/b', '/sos/mesh/xyz', '/settings/other', '/home/x', '/arrival/x', '/guides/4/places'];
    for (final path in unknown) {
      test('rejects "$path"', () => expect(Routes.isKnown(path), isFalse));
    }
  });

  test('builders encode path segments', () {
    expect(Routes.group('a b'), '/groups/a%20b');
    expect(Routes.groupLive('g1', 's/1'), '/groups/g1/live/s%2F1');
    expect(Routes.conversation('dm-1'), '/chat/dm-1');
    expect(Routes.alert('7'), '/alerts/7');
    expect(Routes.meshSos('0a0b0c0d'), '/sos/mesh/0a0b0c0d');
    expect(Routes.mesh, '/sos/mesh');
  });

  test('tab paths map to shell indices', () {
    expect(Routes.tabs, ['/home', '/chat', '/trip', '/map']);
    expect(Routes.tabIndexOf('/chat'), 1);
    expect(Routes.tabIndexOf('/map'), 3);
    expect(Routes.tabIndexOf('/groups/g1'), -1);
  });

  group('linkAction', () {
    test('screens outside the tabs open on top of the shell when it is showing', () {
      expect(linkAction('/settings', currentPath: '/home', signedIn: true), LinkAction.push);
      expect(linkAction('/profile', currentPath: '/chat/c-1', signedIn: true), LinkAction.push);
      expect(linkAction('/groups/g1', currentPath: '/home', signedIn: true), LinkAction.push); // a group's page: over the shell
      expect(linkAction('/models?x=1', currentPath: '/map', signedIn: true), LinkAction.push);
      expect(linkAction('/alerts/3', currentPath: '/home', signedIn: true), LinkAction.push);
    });
    test('tabs and routes nested under tabs keep the shell by going there', () {
      expect(linkAction('/trip/import', currentPath: '/home', signedIn: true), LinkAction.go);
      expect(linkAction('/map', currentPath: '/home', signedIn: true), LinkAction.go);
      expect(linkAction('/assistant', currentPath: '/home', signedIn: true), LinkAction.go);
    });
    test('without a shell on screen (cold start, signed out) links just go', () {
      expect(linkAction('/settings', currentPath: '/splash', signedIn: true), LinkAction.go);
      expect(linkAction('/settings', currentPath: '/settings', signedIn: true), LinkAction.go);
      expect(linkAction('/settings', currentPath: '/home', signedIn: false), LinkAction.go);
    });
  });

  group('authRedirect', () {
    test('the update page opens signed in or out', () {
      expect(authRedirect(AuthStatus.signedOut, Uri.parse('/update')), isNull);
      expect(authRedirect(AuthStatus.signedIn, Uri.parse('/update')), isNull);
    });
    Uri u(String s) => Uri.parse(s);

    test('unknown status parks every route on the splash and remembers it', () {
      expect(authRedirect(AuthStatus.unknown, u('/groups/g1')), '/splash?from=%2Fgroups%2Fg1');
      expect(authRedirect(AuthStatus.unknown, u('/splash')), isNull);
    });

    test('signed-in splash continues to the remembered route, else home', () {
      expect(authRedirect(AuthStatus.signedIn, u('/splash?from=%2Fgroups%2Fg1')), '/groups/g1');
      expect(authRedirect(AuthStatus.signedIn, u('/splash')), '/home');
      expect(authRedirect(AuthStatus.signedIn, u('/splash?from=%2Fnope')), '/home');
      expect(authRedirect(AuthStatus.signedIn, u('/splash?from=%2Flogin')), '/home');
    });

    test('signed-out users only see the public routes', () {
      expect(authRedirect(AuthStatus.signedOut, u('/splash?from=%2Fgroups%2Fg1')), '/welcome');
      expect(authRedirect(AuthStatus.signedOut, u('/home')), '/welcome');
      expect(authRedirect(AuthStatus.signedOut, u('/login')), isNull);
      expect(authRedirect(AuthStatus.signedOut, u('/register')), isNull);
    });

    test('signed-in users skip the public routes', () {
      expect(authRedirect(AuthStatus.signedIn, u('/welcome')), '/home');
      expect(authRedirect(AuthStatus.signedIn, u('/login')), '/home');
      expect(authRedirect(AuthStatus.signedIn, u('/groups/g1')), isNull);
    });
  });

  group('AuthState', () {
    test('resolves locally from the stored token without the network', () async {
      final state = AuthState.forTesting();
      expect(state.status, AuthStatus.unknown);
      expect(await state.resolveLocally(readToken: () async => 'jwt'), AuthStatus.signedIn);
      final out = AuthState.forTesting();
      expect(await out.resolveLocally(readToken: () async => null), AuthStatus.signedOut);
    });

    test('session expiry only signs out a signed-in user and clears the token', () async {
      var cleared = 0;
      final state = AuthState.forTesting();
      await state.sessionExpired(clearTokens: () async => cleared++);
      expect(state.status, AuthStatus.unknown);
      expect(cleared, 0);
      state.markSignedIn();
      var notified = 0;
      state.addListener(() => notified++);
      await state.sessionExpired(clearTokens: () async => cleared++);
      expect(state.status, AuthStatus.signedOut);
      expect(cleared, 1);
      expect(notified, 1);
    });
  });
}
