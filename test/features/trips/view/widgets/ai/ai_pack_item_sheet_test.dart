import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pack_log/features/items/model/item_model.dart';
import 'package:pack_log/features/trips/model/trip_model.dart';
import 'package:pack_log/features/trips/view/widgets/ai/ai_pack_item_sheet.dart';
import 'package:pack_log/shared/theme/app_theme.dart';
import 'package:pack_log/shared/widgets/ds_field.dart';
import 'package:pack_log/shared/widgets/ds_icon_button.dart';

import '../../../../../helpers/memory_asset_loader.dart';

final _calzini = TripItem(
  id: 'g1',
  name: 'Calzini',
  category: ItemCategory.vestiti,
  quantity: 5,
  originHouseId: 'h1',
);

void main() {
  final renamed = <String>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(renamed.clear);

  Future<void> pumpSheet(WidgetTester tester, {required bool suggested}) async {
    await tester.pumpWidget(
      ProviderScope(
        child: EasyLocalization(
          supportedLocales: const [Locale('it', 'IT'), Locale('en', 'US')],
          path: 'assets/translations',
          assetLoader: MemoryAssetLoader(readAppTranslations()),
          fallbackLocale: const Locale('en', 'US'),
          startLocale: const Locale('it', 'IT'),
          saveLocale: false,
          child: Builder(
            builder: (context) => MaterialApp(
              theme: AppTheme.dark,
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => unawaited(
                      showAiPackItemSheet(
                        context,
                        item: _calzini,
                        available: 5,
                        onQuantity: (_) {},
                        onRemove: () {},
                        suggested: suggested,
                        onRename: (name) async => renamed.add(name),
                      ),
                    ),
                    child: const Text('apri'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  final check = find.byKey(const Key('suggested_item_rename'));
  VoidCallback? onCheck(WidgetTester tester) =>
      tester.widget<DsIconButton>(check).onPressed;

  testWidgets('il nome si cambia solo per un suggerito', (tester) async {
    await pumpSheet(tester, suggested: false);
    expect(find.byType(DsTextField), findsNothing);
    expect(find.text('Suggerito da PackLog'), findsNothing);
  });

  testWidgets('un suggerito mostra il segno e il nome da cambiare', (
    tester,
  ) async {
    await pumpSheet(tester, suggested: true);

    expect(find.text('Suggerito da PackLog'), findsOneWidget);
    expect(find.byType(DsTextField), findsOneWidget);
    expect(
      find.text('Resta lo stesso oggetto, nella tua casa e in valigia.'),
      findsOneWidget,
    );
  });

  testWidgets('check spento con nome vuoto o uguale', (tester) async {
    await pumpSheet(tester, suggested: true);

    expect(onCheck(tester), isNull);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(onCheck(tester), isNull);
    await tester.enterText(find.byType(TextField), ' Calzini ');
    await tester.pump();
    expect(onCheck(tester), isNull);
  });

  testWidgets('check rinomina con il nome pulito e chiude il foglio', (
    tester,
  ) async {
    await pumpSheet(tester, suggested: true);

    await tester.enterText(find.byType(TextField), ' Calzini neri ');
    await tester.pump();
    await tester.tap(check);
    await tester.pumpAndSettle();

    expect(renamed, ['Calzini neri']);
    expect(find.byType(DsTextField), findsNothing);
  });

  testWidgets('invio dalla tastiera rinomina', (tester) async {
    await pumpSheet(tester, suggested: true);

    await tester.enterText(find.byType(TextField), 'Calzini da trekking');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(renamed, ['Calzini da trekking']);
  });
}
