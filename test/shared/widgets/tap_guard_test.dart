import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pack_log/shared/theme/app_motion.dart';
import 'package:pack_log/shared/widgets/tap_guard.dart';

const _button = Key('bottone');

Future<void> _pump(WidgetTester tester, VoidCallback? onTap) =>
    tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TapGuard(
          onTap: onTap,
          builder: (_, onTap) => GestureDetector(
            key: _button,
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: const SizedBox(width: 100, height: 50),
          ),
        ),
      ),
    );

void main() {
  testWidgets('due tocchi ravvicinati avviano l\'azione una volta sola', (
    tester,
  ) async {
    var calls = 0;
    await _pump(tester, () => calls++);

    await tester.tap(find.byKey(_button));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(_button));

    expect(calls, 1);
  });

  testWidgets('passata la pausa il tocco riparte', (tester) async {
    var calls = 0;
    await _pump(tester, () => calls++);

    await tester.tap(find.byKey(_button));
    await tester.pump(AppMotion.tapCooldown);
    await tester.tap(find.byKey(_button));

    expect(calls, 2);
  });

  testWidgets('con un\'azione async il bottone resta bloccato finché finisce', (
    tester,
  ) async {
    var calls = 0;
    final done = Completer<void>();
    await _pump(tester, () async {
      calls++;
      await done.future;
    });

    await tester.tap(find.byKey(_button));
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(_button));
    expect(calls, 1);

    done.complete();
    await tester.pump();
    await tester.tap(find.byKey(_button));
    expect(calls, 2);
  });

  testWidgets(
    'un\'azione async fallita sblocca il bottone e riporta l\'errore',
    (tester) async {
      var calls = 0;
      await _pump(tester, () async {
        calls++;
        throw StateError('salvataggio fallito');
      });

      await tester.tap(find.byKey(_button));
      await tester.pump();
      expect(tester.takeException(), isA<StateError>());

      await tester.pump(AppMotion.tapCooldown);
      await tester.tap(find.byKey(_button));
      await tester.pump();
      expect(calls, 2);
      expect(tester.takeException(), isA<StateError>());
    },
  );

  testWidgets('se la pagina aperta dal bottone si chiude senza finire '
      'l\'attesa, il bottone si sblocca tornando in primo piano', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TapGuard(
            onTap: () async {
              calls++;
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Text('dettaglio'),
                ),
              );
              // Come go_router dopo un `go`: l'attesa non finisce mai.
              await Completer<void>().future;
            },
            builder: (_, onTap) => GestureDetector(
              key: _button,
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: const SizedBox(width: 100, height: 50),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(_button));
    await tester.pumpAndSettle();
    expect(find.text('dettaglio'), findsOneWidget);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_button));
    await tester.pumpAndSettle();

    expect(calls, 2);
  });

  testWidgets('senza azione il bottone è spento', (tester) async {
    await _pump(tester, null);
    expect(tester.widget<GestureDetector>(find.byKey(_button)).onTap, isNull);
  });
}
