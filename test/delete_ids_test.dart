// Deleting a hike deletes exactly that hike, on the account and on this phone, whatever the entry
// point, among hikes with the same title and day. Synthetic hikes only.

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/tracks/tracks.dart';
import 'package:aret/features/tracks/tracks_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';
import 'tracks_test.dart' show summary;

const _channel = MethodChannel('app.aret/free_recording');

// The iPhone names recordings with upper-case UUIDs, the server answers in lower case
const _phone = 'A1111111-1111-4111-8111-111111111111';
const _account = 'c2222222-2222-4222-8222-222222222222';
const _both = 'B3333333-3333-4333-8333-333333333333';
const _running = 'D4444444-4444-4444-8444-444444444444';
const _novemberPhone = 'E5555555-5555-4555-8555-555555555555';
const _novemberAccount = 'f6666666-6666-4666-8666-666666666666';

/// The account's tracks, already loaded.
class _Remote extends Tracks {
  _Remote(this.items);

  final List<TrackSummary> items;

  @override
  TracksState build() => TracksState(items: items, list: const AsyncData(null));
}

/// A recording on this phone as the native side lists it.
Map<String, Object?> _local(String id, DateTime started) => {
  'id': id,
  'title': 'Pania',
  'started': started.millisecondsSinceEpoch / 1000,
  'seconds': 1500.0,
  'points': 4,
  'completed': true,
};

/// A track on the account.
Map<String, Object?> _remote(String id, DateTime started) => {
  ...summary(id, 'Pania', '12-10'),
  'started_at': started.toIso8601String(),
  'ended_at': started.add(const Duration(hours: 3)).toIso8601String(),
};

/// Four fixes going north.
final _fixes = [
  for (var i = 0; i < 4; i++)
    {
      'lat': 44.0 + i * .001,
      'lon': 10.0,
      'time': DateTime.utc(2026, 12, 10, 8, i).millisecondsSinceEpoch / 1000,
    },
];

void main() {
  late List<Map<String, Object?>> local;
  late List<String> phoneDeletes;
  late FakeApi api;

  /// The list (and a hike's detail behind it): five stopped hikes called "Pania", three on
  /// 10 December and two in November, and a running one partly on the account.
  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    local = [
      _local(_phone, DateTime.utc(2026, 12, 10, 12)),
      _local(_both, DateTime.utc(2026, 12, 10, 11)),
      _local(_novemberPhone, DateTime.utc(2026, 11, 20, 12)),
    ];
    phoneDeletes = [];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'status':
          return {'recording': true, 'points': 4, 'id': _running, 'title': 'Pania'};
        case 'list':
          return local;
        case 'points':
          return _fixes.skip((call.arguments as Map)['from'] as int).toList();
        case 'delete':
          phoneDeletes.add(call.arguments as String);
          local = [...local]..removeWhere((r) => r['id'] == call.arguments);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    api = FakeApi({
      // The server's ids are UUIDs: either case finds the track
      for (final id in [_account, _both, _novemberAccount, _running])
        for (final spelled in [id.toLowerCase(), id.toUpperCase()])
          '/api/tracks/v1/tracks/$spelled': (_) => (status: 204, body: ''),
    });
    SharedPreferences.setMockInitialValues({
      'recording.sync': false,
      'recording.uploaded.$_both': 4,
      'recording.closed.$_both': true,
    });
    final preferences = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/tracks',
      routes: [
        GoRoute(
          path: '/tracks',
          builder: (_, _) => const Scaffold(body: TracksScreen()),
          routes: [
            GoRoute(
              path: ':id',
              builder: (_, state) => Scaffold(
                body: SingleChildScrollView(
                  child: TrackDetailPanel(id: state.pathParameters['id']!, onMark: (_) {}),
                ),
              ),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          aretApiProvider.overrideWithValue(AretApi(api.dio())),
          sharedPreferencesProvider.overrideWithValue(preferences),
          freeRecordingSupportedProvider.overrideWithValue(true),
          tracksProvider.overrideWith(
            () => _Remote([
              for (final (id, started) in [
                (_running.toLowerCase(), DateTime.utc(2026, 12, 10, 13)),
                (_both.toLowerCase(), DateTime.utc(2026, 12, 10, 11)),
                (_account, DateTime.utc(2026, 12, 10, 10)),
                (_novemberAccount, DateTime.utc(2026, 11, 20, 10)),
              ])
                TrackSummary.fromJson(_remote(id, started)),
            ]),
          ),
          trackDetailProvider.overrideWith(
            (ref, id) async => TrackDetail.fromJson({
              ..._remote(id, DateTime.utc(2026, 12, 10, 10)),
              'points': [
                for (final f in _fixes)
                  {
                    'lat': f['lat'],
                    'lon': f['lon'],
                    'time': DateTime.fromMillisecondsSinceEpoch(
                      ((f['time']! as num) * 1000).round(),
                      isUtc: true,
                    ).toIso8601String(),
                  },
              ],
              'breaks': <Object>[],
            }),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The ids of the stopped hikes listed, in lower case, top to bottom.
  List<String> rows(WidgetTester tester) => [
    for (final card in tester.widgetList<ActivityCard>(find.byType(ActivityCard)))
      if (card.activity case final activity?) activity.id.toLowerCase(),
  ];

  /// The ids the account was asked to delete, in lower case.
  List<String> accountDeletes() => [
    for (final request in api.requests)
      if (request.method == 'DELETE') request.uri.pathSegments.last.toLowerCase(),
  ];

  Finder card(String id) => find.byWidgetPredicate(
    (w) => w is ActivityCard && w.activity?.id.toLowerCase() == id.toLowerCase(),
  );

  /// The account's answer, the phone's list again, then the frames after them.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  final all = [_phone, _both, _account, _novemberPhone, _novemberAccount];
  final hikes = [
    (_phone, 'only on this phone', onPhone: true, onAccount: false, where: 'from this iPhone'),
    (
      _both,
      'on both',
      onPhone: true,
      onAccount: true,
      where: 'from this iPhone and from your account',
    ),
    (_account, 'only on the account', onPhone: false, onAccount: true, where: 'from your account'),
    (
      _novemberPhone,
      'only on this phone, after the month',
      onPhone: true,
      onAccount: false,
      where: 'from this iPhone',
    ),
    (
      _novemberAccount,
      'only on the account, after the month',
      onPhone: false,
      onAccount: true,
      where: 'from your account',
    ),
  ];

  testWidgets('the list: the running hike on top without a delete button, then by date', (
    tester,
  ) async {
    await pump(tester);
    expect(rows(tester), [for (final id in all) id.toLowerCase()]);
    expect(find.text('DECEMBER 2026'), findsOneWidget);
    expect(find.text('NOVEMBER 2026'), findsOneWidget);
    final runningCard = find.byWidgetPredicate((w) => w is ActivityCard && w.activity == null);
    expect(runningCard, findsOneWidget);
    expect(
      find.descendant(of: runningCard, matching: find.byIcon(Icons.delete_outline)),
      findsNothing,
    );
    expect(find.byIcon(Icons.delete_outline), findsNWidgets(all.length));
  });

  for (final (id, kind, :onPhone, :onAccount, :where) in hikes) {
    for (final entry in ['its card\'s button', 'its detail']) {
      testWidgets('$kind, from $entry: exactly that hike goes', (tester) async {
        await pump(tester);
        if (entry == 'its detail') {
          await tester.tap(card(id));
          await tester.pumpAndSettle();
          expect(find.byType(TracksScreen), findsNothing);
          final button = find.widgetWithText(FilledButton, 'Delete');
          await tester.ensureVisible(button);
          await tester.tap(button);
        } else {
          await tester.tap(
            find.descendant(of: card(id), matching: find.byIcon(Icons.delete_outline)),
          );
        }
        await tester.pumpAndSettle();
        expect(
          find.byType(TrackDetailPanel),
          entry == 'its detail' ? findsOneWidget : findsNothing,
        );
        final dialog = find.byType(Dialog);
        for (final text in ['Delete activity?', 'Pania', 'It will be removed $where.']) {
          expect(find.descendant(of: dialog, matching: find.text(text)), findsOneWidget);
        }
        await tester.tap(find.descendant(of: dialog, matching: find.text('Delete')));
        await settle(tester);
        expect(accountDeletes(), [if (onAccount) id.toLowerCase()]);
        expect(phoneDeletes, [if (onPhone) id]);
        expect(find.byType(TracksScreen), findsOneWidget, reason: 'back to the list');
        expect(rows(tester), [
          for (final other in all)
            if (other != id) other.toLowerCase(),
        ]);
      });
    }
  }

  testWidgets('the lists change while the dialog asks: still the hike it named', (tester) async {
    await pump(tester);
    await tester.tap(
      find.descendant(of: card(_account), matching: find.byIcon(Icons.delete_outline)),
    );
    await tester.pumpAndSettle();
    // The phone's list and the account's change underneath (a sync, a refresh)
    final container = ProviderScope.containerOf(tester.element(find.byType(TracksScreen)));
    local = [local[1], local[2]];
    container.invalidate(localRecordingsProvider);
    container.read(tracksProvider.notifier).drop(_novemberAccount);
    await settle(tester);
    expect(rows(tester), [_both, _account, _novemberPhone].map((id) => id.toLowerCase()));
    await tester.tap(find.text('Delete').last);
    await settle(tester);
    expect(accountDeletes(), [_account]);
    expect(phoneDeletes, isEmpty);
    expect(rows(tester), [_both, _novemberPhone].map((id) => id.toLowerCase()));
  });
}
