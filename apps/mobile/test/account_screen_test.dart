import 'dart:convert';
import 'dart:io';

import 'package:croptimum_cloud_bridge/croptimum_cloud_bridge.dart';
import 'package:croptimum_contracts/croptimum_contracts.dart';
import 'package:croptimum_mobile/app/account_composition.dart';
import 'package:croptimum_mobile/app/croptimum_app.dart';
import 'package:croptimum_mobile/features/account/account_screen.dart';
// The app still uses the built-in Material library, like its other screens.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/cloud_fixtures.dart' show MemorySettings;

const _email = 'farmer@example.test';
const _password = 'not-a-real-password';
const _storageChannel = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);

class _Store implements TokenStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String refreshToken) async => value = refreshToken;

  @override
  Future<void> clear() async => value = null;
}

class _Server {
  final calls = <String>[];
  final status = <String, int>{};
  bool offline = false;
  bool termsCurrent = true;
  Map<String, Object?>? registered;

  Future<HttpReply> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    required List<int> body,
    required Duration timeout,
    Future<void>? cancel,
  }) async {
    final route = uri.path.replaceFirst('/auth/', '');
    calls.add(route);
    if (offline) throw const SocketException('down');
    if (route == 'register') {
      registered = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
    }
    if (route == 'me/consents') termsCurrent = true;
    final Object json = switch (route) {
      'login' || 'refresh' => {
        'access_token': 'fake-access',
        'refresh_token': 'fake-refresh',
      },
      _ => {
        'first_name': 'Test',
        'last_name': 'Farmer',
        'email': _email,
        'terms_current': termsCurrent,
      },
    };
    final usual = switch (route) {
      'register' => 201,
      'logout' => 204,
      _ => 200,
    };
    return HttpReply(
      statusCode: status[route] ?? usual,
      body: utf8.encode(jsonEncode(json)),
    );
  }
}

void main() {
  late _Server server;
  late _Store store;
  AccountSession? made;

  // Made on first use, inside the test's zone: the fake clock only runs
  // futures that were created there.
  AccountSession session() => made ??= createAccountSession(
    'https://cloud.example.test',
    store: store,
    transport: server.send,
  )!;

  setUp(() {
    server = _Server();
    store = _Store();
    made = null;
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: AccountScreen(session: session())),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    final field = find.descendant(
      of: find.byKey(Key(key)),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
  }

  String passwordText(WidgetTester tester) => tester
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('account-password')),
          matching: find.byType(EditableText),
        ),
      )
      .controller
      .text;

  Future<void> signIn(WidgetTester tester) async {
    await type(tester, 'account-email', _email);
    await type(tester, 'account-password', _password);
    await press(tester, find.byKey(const Key('account-sign-in')));
  }

  testWidgets('signs in, shows the farmer and signs out again', (tester) async {
    await open(tester);
    await signIn(tester);

    expect(find.text('Test Farmer'), findsOneWidget);
    expect(store.value, 'fake-refresh');

    await press(tester, find.text('Sign out'));
    expect(find.byKey(const Key('account-sign-in')), findsOneWidget);
    expect(passwordText(tester), isEmpty);
    expect(store.value, isNull);
  });

  testWidgets('says what went wrong and clears the password', (tester) async {
    await open(tester);
    server.status['login'] = 401;
    await signIn(tester);
    expect(find.text('The email or password is not correct.'), findsOneWidget);
    expect(passwordText(tester), isEmpty);

    server.offline = true;
    await signIn(tester);
    expect(
      find.text('No connection. Check your internet and try again.'),
      findsOneWidget,
    );
  });

  testWidgets('an account needs all three boxes', (tester) async {
    await open(tester);
    await press(tester, find.text('Create an account'));
    await type(tester, 'account-first-name', 'Test');
    await type(tester, 'account-last-name', 'Farmer');
    await type(tester, 'account-email', _email);
    await type(tester, 'account-password', _password);
    for (var i = 0; i < 3; i++) {
      expect(
        tester.widget<CheckboxListTile>(find.byKey(Key('consent-$i'))).value,
        isFalse,
      );
    }
    for (final box in [0, 1]) {
      await press(tester, find.byKey(Key('consent-$box')));
    }
    await press(tester, find.byKey(const Key('account-create')));
    expect(
      find.text('Tick all three boxes to create an account.'),
      findsOneWidget,
    );
    expect(server.calls, isEmpty);

    await press(tester, find.byKey(const Key('consent-2')));
    await press(tester, find.byKey(const Key('account-create')));
    expect(server.calls, ['register', 'login', 'me']);
    expect(server.registered, isNot(contains('role')));
    expect(server.registered, isNot(contains('phone')));
    expect(find.text('Test Farmer'), findsOneWidget);
  });

  testWidgets('an email already in use is explained', (tester) async {
    server.status['register'] = 409;
    await open(tester);
    await press(tester, find.text('Create an account'));
    await type(tester, 'account-first-name', 'Test');
    await type(tester, 'account-last-name', 'Farmer');
    await type(tester, 'account-email', _email);
    await type(tester, 'account-password', _password);
    for (var i = 0; i < 3; i++) {
      await press(tester, find.byKey(Key('consent-$i')));
    }
    await press(tester, find.byKey(const Key('account-create')));
    expect(
      find.text('An account with this email already exists.'),
      findsOneWidget,
    );
  });

  testWidgets('asks for consent and only sends it when given', (tester) async {
    server.termsCurrent = false;
    await open(tester);
    await signIn(tester);

    await press(tester, find.byKey(const Key('account-agree')));
    expect(find.text('Tick all three boxes to continue.'), findsOneWidget);
    expect(server.calls, isNot(contains('me/consents')));

    for (var i = 0; i < 3; i++) {
      await press(tester, find.byKey(Key('consent-$i')));
    }
    await press(tester, find.byKey(const Key('account-agree')));
    expect(server.calls, contains('me/consents'));
    expect(find.byKey(const Key('account-agree')), findsNothing);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    server.termsCurrent = false;
    await open(tester);
    expect(tester.takeException(), isNull);
    await press(tester, find.text('Create an account'));
    await press(tester, find.byKey(const Key('account-create')));
    expect(tester.takeException(), isNull);
    await press(tester, find.text('I already have an account'));
    await signIn(tester);
    expect(find.byKey(const Key('account-agree')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the home screen leads to the account when there is a backend', (
    tester,
  ) async {
    await tester.pumpWidget(CroptimumApp(account: session()));
    await press(tester, find.byTooltip('Account'));
    expect(find.byKey(const Key('account-sign-in')), findsOneWidget);
    expect(server.calls, isEmpty);
  });

  testWidgets('nothing changes without a backend address', (tester) async {
    final used = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _storageChannel,
      (call) async {
        used.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _storageChannel,
        null,
      ),
    );
    for (final address in [
      '',
      'not an address',
      'http://cloud.example.test',
      'http://[bad',
    ]) {
      expect(createAccountSession(address), isNull, reason: address);
    }

    await tester.pumpWidget(CroptimumApp(account: createAccountSession('')));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Account'), findsNothing);
    expect(find.text('Ask Croptimum'), findsOneWidget);
    expect(used, isEmpty);
  });

  group('the cloud switches', () {
    late MemorySettings settings;

    Future<void> openSignedIn(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AccountScreen(session: session(), settings: settings),
        ),
      );
      await tester.pumpAndSettle();
      await signIn(tester);
    }

    SwitchListTile tile(WidgetTester tester, String key) =>
        tester.widget<SwitchListTile>(find.byKey(Key(key)));

    setUp(() => settings = MemorySettings());

    testWidgets('are off, and sharing waits for the first', (tester) async {
      await openSignedIn(tester);

      for (final key in ['cloud-use', 'cloud-location', 'cloud-photos']) {
        expect(tile(tester, key).value, isFalse, reason: key);
      }
      expect(tile(tester, 'cloud-location').onChanged, isNull);
      expect(tile(tester, 'cloud-photos').onChanged, isNull);

      await press(tester, find.byKey(const Key('cloud-use')));
      await press(tester, find.byKey(const Key('cloud-location')));

      expect(settings.value.preference, ModePreference.hybrid);
      expect(settings.value.sharingPolicy.allowLocation, isTrue);
      expect(settings.value.sharingPolicy.allowPhotoUpload, isFalse);

      await press(tester, find.byKey(const Key('cloud-use')));

      expect(settings.value.preference, ModePreference.mobile);
      expect(tile(tester, 'cloud-photos').onChanged, isNull);
    });

    testWidgets('fit a narrow phone with large text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);

      await openSignedIn(tester);
      await tester.ensureVisible(find.byKey(const Key('cloud-photos')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
