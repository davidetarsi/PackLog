import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/analytics/core_analytics_service.dart';
import '../../../shared/helpers/search_match.dart';
import '../../../shared/theme/app_spacing.dart';
import '../../../shared/widgets/ds_field.dart';
import '../../../shared/widgets/ds_field_label.dart';
import '../../../shared/widgets/ds_form_sheet.dart';
import '../../../shared/widgets/ds_error_state.dart';
import '../../../shared/widgets/ds_inline_error.dart';
import '../../../shared/widgets/ds_not_found_state.dart';
import '../../../shared/widgets/ds_settings.dart';
import '../../../shared/widgets/ds_text_button.dart';
import '../../items/model/item_model.dart';
import '../../items/providers/item_provider.dart';
import '../../items/widgets/rapid_fire_input.dart';
import '../helpers/kit_draft_save.dart';
import '../helpers/kit_uses_choice.dart';
import '../model/kit_model.dart';
import '../providers/kit_provider.dart';
import '../repositories/kit_repository.dart';
import 'widgets/kit_house_matches.dart';
import 'widgets/kit_item_row.dart';
import 'widgets/kit_uses_picker.dart';

/// Nuovo kit e modifica: il nome, le pillole d'uso, "Nel kit" e il Rapid Fire
/// per aggiungere oggetti. Tutto resta in bozza fino a "Salva"; la schermata
/// si chiude con `true` se il kit è stato salvato.
class KitEditorScreen extends ConsumerStatefulWidget {
  const KitEditorScreen({
    super.key,
    required this.houseId,
    this.kitId,
    this.initialItemIds = const [],
    this.focusAdd = false,
  });

  final String houseId;

  /// Il kit da modificare; senza, ne nasce uno nuovo.
  final String? kitId;

  /// Oggetti già dentro il kit nuovo (dalla selezione della casa).
  final List<String> initialItemIds;

  /// Il Rapid Fire parte con la tastiera su.
  final bool focusAdd;

  @override
  ConsumerState<KitEditorScreen> createState() => _KitEditorScreenState();
}

class _KitEditorScreenState extends ConsumerState<KitEditorScreen> {
  final _name = TextEditingController();
  KitUsesChoice _uses = const KitUsesChoice();

  /// Id oggetto → copie, nell'ordine in cui sono entrati.
  late final Map<String, int> _items = {
    for (final id in widget.initialItemIds) id: 1,
  };
  String _query = '';
  KitModel? _existing;
  bool _hydrated = false;

  /// Si modifica, si salva o c'è un errore da mostrare: una cosa alla volta.
  _EditorStatus _status = const _Editing();
  final _errorKey = GlobalKey();

  bool get _isNew => widget.kitId == null;
  bool get _busy => _status is _Saving;
  bool get _canSave => _name.text.trim().isNotEmpty && !_busy;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _hydrate(KitModel kit) {
    if (_hydrated) return;
    _hydrated = true;
    _existing = kit;
    _name.text = kit.name;
    _uses = KitUsesChoice.of(kit);
    _items
      ..clear()
      ..addEntries(kit.items.map((i) => MapEntry(i.itemId, i.copies)));
  }

  void _onNameChanged(String name) => setState(() {
    if (_isNew) _uses = _uses.withName(name);
  });

  void _addItem(String itemId, int copies) {
    if (!_items.containsKey(itemId) && _items.length >= kMaxItemsPerKit) {
      _showError('kits.limit_items'.tr(args: ['$kMaxItemsPerKit']));
      return;
    }
    setState(() {
      _status = const _Editing();
      _items[itemId] = copies;
    });
  }

  void _showError(String message, {bool canRetry = false}) {
    setState(() => _status = _Failed(message, canRetry: canRetry));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final errorContext = _errorKey.currentContext;
      if (mounted && errorContext != null) {
        Scrollable.ensureVisible(
          errorContext,
          alignment: 1,
          duration: const Duration(milliseconds: 180),
        );
      }
    });
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _status = const _Saving());
    final notifier = ref.read(kitNotifierProvider(widget.houseId).notifier);
    final analytics = ref.read(coreAnalyticsServiceProvider);
    try {
      await saveKitDraft(
        notifier,
        existing: _existing,
        name: _name.text,
        activities: _uses.activities,
        transports: _uses.transports,
        items: _items,
        onCreated: (kit) {
          _existing = kit;
          // Il kit esiste: si conta qui, anche se gli oggetti poi falliscono.
          analytics.trackKitCreated(
            items: _items.length,
            uses: _uses.activities.length + _uses.transports.length,
          );
        },
      );
      if (mounted) context.pop(true);
    } on KitLimitException catch (e) {
      if (!mounted) return;
      _showError(
        (e.limit == kMaxKitsPerHouse ? 'kits.limit_kits' : 'kits.limit_items')
            .tr(args: ['${e.limit}']),
      );
    } catch (_) {
      if (!mounted) return;
      _showError('errors.save_error'.tr(), canRetry: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isNew) return _scaffold(_form());
    return ref
        .watch(kitNotifierProvider(widget.houseId))
        .when(
          loading: () => _hydrated
              ? _scaffold(_form())
              : _scaffold(
                  const Center(child: CircularProgressIndicator()),
                  hasFooter: false,
                ),
          error: (error, _) => _hydrated
              ? _scaffold(_form(), loadError: 'errors.load_failed'.tr())
              : _scaffold(
                  DsErrorState(
                    error: error,
                    title: 'errors.load_failed'.tr(),
                    onRetry: _retryLoad,
                  ),
                  hasFooter: false,
                  expand: true,
                ),
          data: (kits) {
            final kit = kits.where((k) => k.id == widget.kitId).firstOrNull;
            if (kit == null && !_hydrated) {
              return _scaffold(
                DsNotFoundState(
                  icon: Icons.inventory_2_outlined,
                  title: 'kits.not_found'.tr(),
                  actionLabel: 'common.close'.tr(),
                  onAction: () => context.pop(),
                ),
                hasFooter: false,
                expand: true,
              );
            }
            if (kit != null) _hydrate(kit);
            return _scaffold(_form());
          },
        );
  }

  void _retryLoad() => ref.invalidate(kitNotifierProvider(widget.houseId));

  Widget _scaffold(
    Widget body, {
    bool hasFooter = true,
    bool expand = false,
    String? loadError,
  }) {
    final sheet = DsFormSheet(
      title: (_isNew ? 'kits.new_title' : 'kits.edit_title').tr(),
      actions: [
        DsTextButton(
          key: const Key('kit_save'),
          label: 'common.save'.tr(),
          accent: true,
          onPressed: _canSave ? _save : null,
        ),
      ],
      isBusy: _busy,
      expand: expand,
      padding: EdgeInsets.all(context.spacingMd),
      footer: hasFooter
          ? Padding(
              padding: EdgeInsets.symmetric(
                horizontal: context.spacingMd,
                vertical: context.spacingSm,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (loadError != null)
                    DsInlineError(message: loadError, onRetry: _retryLoad),
                  if (_status case _Failed(:final message, :final canRetry))
                    DsInlineError(
                      key: _errorKey,
                      message: message,
                      onRetry: canRetry ? _retrySave : null,
                    ),
                  AbsorbPointer(
                    absorbing: _busy,
                    child: RapidFireInput(
                      houseId: widget.houseId,
                      autofocus: widget.focusAdd,
                      enabled: !_busy,
                      onTextChanged: (q) => setState(() => _query = q),
                      onItemCreated: (item) =>
                          _addItem(item.id, item.quantity ?? 1),
                    ),
                  ),
                ],
              ),
            )
          : null,
      child: body,
    );
    return ExcludeFocus(excluding: _busy, child: sheet);
  }

  void _retrySave() {
    setState(() => _status = const _Editing());
    _save();
  }

  Widget _form() {
    final houseItems =
        ref.watch(itemNotifierProvider(widget.houseId)).valueOrNull ??
        const <ItemModel>[];
    final byId = {for (final item in houseItems) item.id: item};
    final inKit = [
      for (final e in _items.entries)
        if (byId.containsKey(e.key)) (byId[e.key]!, e.value),
    ];
    final matches = _query.trim().length < 2
        ? const <ItemModel>[]
        : [
            for (final item in houseItems)
              if (!_items.containsKey(item.id) &&
                  matchesSearch(item.name, _query))
                item,
          ];

    // Toccare i contenuti legati al campo non lo chiude.
    return TapRegion(
      groupId: rapidFireTapRegionGroup,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DsFieldLabel('kits.name_label'.tr()),
          DsTextField(
            key: const Key('kit_name_field'),
            controller: _name,
            autofocus: _isNew && !widget.focusAdd,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            hintText: 'kits.name_hint'.tr(),
            maxLength: kMaxKitNameLength,
            onChanged: _onNameChanged,
            enabled: !_busy,
          ),
          KitUsesPicker(
            choice: _uses,
            onToggle: (id) => setState(() => _uses = _uses.toggle(id)),
          ),
          DsFieldLabel.prominent('kits.in_kit'.tr(args: ['${inKit.length}'])),
          if (inKit.isNotEmpty)
            DsSettingsGroup(
              children: [
                for (final (item, copies) in inKit)
                  KitItemRow(
                    key: Key('kit_item_row_${item.id}'),
                    name: item.name,
                    copies: copies,
                    onCopiesChanged: (n) => setState(() => _items[item.id] = n),
                    removeKey: Key('kit_item_remove_${item.id}'),
                    onRemove: () => setState(() => _items.remove(item.id)),
                  ),
              ],
            ),
          KitHouseMatches(
            matches: matches,
            onPick: (item) => _addItem(item.id, 1),
          ),
        ],
      ),
    );
  }
}

/// Lo stato del modulo: si modifica, si salva, o un errore (del salvataggio o
/// di un limite) da mostrare sopra il Rapid Fire.
sealed class _EditorStatus {
  const _EditorStatus();
}

final class _Editing extends _EditorStatus {
  const _Editing();
}

final class _Saving extends _EditorStatus {
  const _Saving();
}

final class _Failed extends _EditorStatus {
  const _Failed(this.message, {this.canRetry = false});

  final String message;

  /// Solo un salvataggio fallito si riprova; un limite no.
  final bool canRetry;
}
