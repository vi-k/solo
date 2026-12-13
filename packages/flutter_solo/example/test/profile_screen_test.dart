// Deprecated from Flutter 3.47 for package:material_ui, whose releases
// since 0.0.2 need Flutter 3.44; the floor is Flutter 3.38.1.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_solo_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the fake service takes to answer.
const _fetch = Duration(seconds: 2);

Future<ProfileApi> _open(WidgetTester tester) async {
  final api = ProfileApi();
  await tester.pumpWidget(MaterialApp(home: ProfileScreen(api: api)));

  return api;
}

/// A service that answers with [name] and counts the calls.
class _NamedApi extends ProfileApi {
  final String name;
  int requests = 0;

  _NamedApi(this.name);

  @override
  Future<String> fetchName() async {
    requests++;
    await Future<void>.delayed(_fetch);

    return name;
  }
}

/// Taps [finder] and lets the fetch it starts answer.
Future<void> _loadWith(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
  expect(find.byType(CircularProgressIndicator), findsOneWidget);
  await tester.pump(_fetch);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a load shows the name and says hello', (tester) async {
    await _open(tester);
    await _loadWith(tester, find.text('Load'));

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('hello Ada Lovelace'), findsOneWidget);
  });

  testWidgets('a failed load says why and offers the load again', (
    tester,
  ) async {
    await _open(tester);
    await _loadWith(tester, find.text('Load'));
    await _loadWith(tester, find.byTooltip('Reload'));
    // The third call is the one the service fails.
    await _loadWith(tester, find.byTooltip('Reload'));

    expect(find.text('the network is having a day'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await _loadWith(tester, find.text('Load'));
    expect(find.text('Ada Lovelace'), findsOneWidget);
  });

  testWidgets('Cancel stops the load and offers it again', (tester) async {
    final api = await _open(tester);
    await tester.tap(find.text('Load'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Load'), findsOneWidget);
    expect(
      find.byType(SnackBar),
      findsNothing,
      reason: 'Cancelled says nothing',
    );

    // The call the job gave up on still answers, to nobody.
    await tester.pump(_fetch);
    await tester.pumpAndSettle();
    expect(find.text('Load'), findsOneWidget);
    expect(api.calls, 1);
  });

  testWidgets('Cancel on the load the service fails leaves no error behind', (
    tester,
  ) async {
    final api = await _open(tester);
    await _loadWith(tester, find.text('Load'));
    await _loadWith(tester, find.byTooltip('Reload'));
    // The third call is the one the service fails, after the job has
    // walked away from it. A failure of it that reached the zone would
    // fail this test.
    await tester.tap(find.byTooltip('Reload'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pump(_fetch);
    await tester.pumpAndSettle();

    expect(api.calls, 3);
    expect(find.text('Load'), findsOneWidget);
    expect(
      find.text('the network is having a day'),
      findsNothing,
      reason: 'Cancelled says nothing',
    );
  });

  testWidgets('leaving the screen during the load the service fails leaves '
      'no error behind', (tester) async {
    final api = await _open(tester);
    await _loadWith(tester, find.text('Load'));
    await _loadWith(tester, find.byTooltip('Reload'));
    await tester.tap(find.byTooltip('Reload'));
    await tester.pump();
    // Leaving the screen closes the controller, which cancels the load.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(_fetch);
    await tester.pumpAndSettle();

    expect(api.calls, 3);
  });

  testWidgets('a tap while the load runs gets the running job', (tester) async {
    final api = await _open(tester);
    await tester.tap(find.text('Load'));
    await tester.pump();
    await tester.tap(find.byTooltip('Reload'));
    await tester.pump(_fetch);
    await tester.pumpAndSettle();

    expect(api.calls, 1, reason: 'one fetch for the two taps');
    expect(find.text('hello Ada Lovelace'), findsOneWidget);
  });

  testWidgets('a screen handed another api loads from it', (tester) async {
    final first = _NamedApi('Alice');
    final second = _NamedApi('Bob');
    await tester.pumpWidget(MaterialApp(home: ProfileScreen(api: first)));
    await _loadWith(tester, find.text('Load'));
    expect(find.text('Alice'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(home: ProfileScreen(api: second)));
    // The new controller starts from its own state.
    await _loadWith(tester, find.text('Load'));

    expect(find.text('Bob'), findsOneWidget);
    expect(first.requests, 1);
    expect(second.requests, 1);
  });

  testWidgets('a screen handed another api mid-load drops the old load', (
    tester,
  ) async {
    final first = _NamedApi('Alice');
    final second = _NamedApi('Bob');
    await tester.pumpWidget(MaterialApp(home: ProfileScreen(api: first)));
    await tester.tap(find.text('Load'));
    await tester.pump();

    await tester.pumpWidget(MaterialApp(home: ProfileScreen(api: second)));
    await tester.pump(_fetch);
    await tester.pumpAndSettle();

    expect(find.text('Alice'), findsNothing);
    expect(find.text('Load'), findsOneWidget);
    expect(
      find.byType(SnackBar),
      findsNothing,
      reason: 'the closed controller cancelled its load',
    );

    await _loadWith(tester, find.text('Load'));
    expect(find.text('Bob'), findsOneWidget);
    expect(first.requests, 1);
    expect(second.requests, 1);
  });
}
