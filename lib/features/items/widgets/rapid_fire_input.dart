import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../helpers/copies_parser.dart';
import '../model/item_model.dart';
import '../providers/item_provider.dart';
import '../services/category_infer_service.dart';
import '../../../shared/helpers/first_letter_formatter.dart';
import '../../../shared/helpers/snack_bar_helper.dart';
import '../../../shared/theme/app_spacing.dart';
import '../../../shared/theme/app_motion.dart';
import 'category_pill.dart';
import 'rapid_fire_copies_pill.dart';
import 'rapid_fire_submit_button.dart';

/// Gruppo dei tocchi "dentro" il rapid fire. Chi mostra contenuti legati al
/// campo (la pagina "aggiungi" della casa) li avvolge in un [TapRegion] con
/// questo gruppo: toccarli non chiude il campo.
// Le maniglie della selezione Flutter usano il gruppo standard EditableText.
const Object rapidFireTapRegionGroup = EditableText;

/// Chiave di SharedPreferences: la riga che spiega le copie si mostra una
/// volta sola.
const String rapidFireCopiesTipSeenKey = 'rapid_fire_copies_tip_seen';

class RapidFireInput extends ConsumerStatefulWidget {
  final String houseId;
  final String? currentSpaceId;
  final ValueChanged<bool>? onExpandedChanged;
  final double height;

  /// Ogni modifica del testo (anche lo svuotamento dopo il salvataggio).
  final ValueChanged<String>? onTextChanged;

  /// Focus del campo, se lo gestisce il chiamante (la casa lo usa per aprire
  /// la pagina "aggiungi" dallo stato vuoto). Se nullo il campo ne crea uno.
  final FocusNode? focusNode;

  /// Prende il focus appena montato (tastiera su, modalità espansa).
  final bool autofocus;

  /// Chiamato con l'oggetto creato, dopo un salvataggio riuscito.
  final ValueChanged<ItemModel>? onItemCreated;

  /// Come [onItemCreated], ma parte sempre dopo un salvataggio riuscito,
  /// anche se il campo è sparito nel frattempo (un foglio chiuso a metà).
  /// Chi la usa non può toccare lo stato della sua vista senza controllare.
  final ValueChanged<ItemModel>? onItemSaved;

  /// `true` quando parte un salvataggio, `false` quando finisce (riuscito o
  /// no), dopo [onItemSaved]. Come [onItemSaved], la fine arriva anche a campo
  /// sparito.
  final ValueChanged<bool>? onSubmittingChanged;

  /// Segnaposto del campo, al posto di `items.rapid_fire_hint`.
  final String? hintText;

  /// Falso: il campo non si scrive e non invia (stile disabilitato del tema).
  final bool enabled;

  const RapidFireInput({
    super.key,
    required this.houseId,
    this.autofocus = false,
    this.currentSpaceId,
    this.onExpandedChanged,
    this.onTextChanged,
    this.focusNode,
    this.onItemCreated,
    this.onItemSaved,
    this.onSubmittingChanged,
    this.hintText,
    this.enabled = true,
    this.height = 50.0,
  });

  @override
  ConsumerState<RapidFireInput> createState() => _RapidFireInputState();
}

class _RapidFireInputState extends ConsumerState<RapidFireInput> {
  final _textController = TextEditingController();
  FocusNode? _ownFocusNode;
  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownFocusNode ??= FocusNode());
  bool _isExpanded = false;
  ItemCategory? _forcedCategory;
  ({ItemCategory category, InferConfidence confidence})? _inferResult;
  bool _isSubmitting = false;

  /// La pillola ×N e la sua riga di spiegazione. Dopo un tocco sulla pillola
  /// le copie non contano per questo testo; si torna a [_CopiesHint.quiet]
  /// quando il campo si svuota.
  _CopiesHint _hint = _CopiesHint.quiet;

  /// La riga di spiegazione resta solo finché c'è la pillola.
  void _keepTipOnlyWithPill(bool hasPill) {
    if (_hint == _CopiesHint.tip && !hasPill) _hint = _CopiesHint.quiet;
  }

  Future<bool>? _tipSeen;

  /// Le copie lette dal testo, se la pillola è attiva.
  ({String name, int copies})? get _copies =>
      _hint == _CopiesHint.dismissed ? null : parseCopies(_textController.text);

  @override
  void initState() {
    super.initState();
    _tipSeen = _loadTipSeen();
    _focusNode.addListener(_onFocusChanged);
    if (widget.autofocus) {
      // Dopo il primo frame: durante la transizione di route il focus
      // richiesto subito andrebbe perso.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _textController.dispose();
    _ownFocusNode?.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    final expanded = _focusNode.hasFocus;
    if (expanded != _isExpanded) {
      setState(() => _isExpanded = expanded);
      widget.onExpandedChanged?.call(expanded);
    }
  }

  Future<bool> _loadTipSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(rapidFireCopiesTipSeenKey) ?? false;
    } catch (_) {
      // Senza preferenze meglio non mostrare la riga che ripeterla sempre.
      return true;
    }
  }

  /// La prima volta che la pillola compare mostra la riga che la spiega e
  /// ricorda di averlo fatto.
  Future<void> _maybeShowTip() async {
    final seenFuture = _tipSeen;
    if (seenFuture == null) return;
    // Una sola decisione per sessione: dopo questa la riga è "vista".
    _tipSeen = Future.value(true);
    final seen = await seenFuture;
    if (seen || !mounted) return;
    setState(() {
      if (_copies != null) {
        _hint = _CopiesHint.tip;
      } else {
        _keepTipOnlyWithPill(false);
      }
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(rapidFireCopiesTipSeenKey, true);
    } catch (_) {}
  }

  /// Il menu del testo (Incolla, Copia...) vive in un overlay fuori dal campo:
  /// nel gruppo del rapid fire, altrimenti toccarlo conta come tocco fuori e
  /// toglie il focus prima che l'azione parta.
  Widget _buildContextMenu(BuildContext context, EditableTextState state) {
    return TapRegion(
      groupId: rapidFireTapRegionGroup,
      child: AdaptiveTextSelectionToolbar.editableText(
        editableTextState: state,
      ),
    );
  }

  /// Il nome su cui ragiona la categoria: senza il numero delle copie, se la
  /// pillola è attiva.
  String _nameForInference(String value) => (_copies?.name ?? value).trim();

  void _handleTextChanged(String value) {
    widget.onTextChanged?.call(value);
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _inferResult = null;
        _hint = _CopiesHint.quiet;
      });
      return;
    }
    final hasPill = _copies != null;
    if (hasPill) {
      _maybeShowTip();
    }
    if (_forcedCategory == null) {
      final service = ref.read(categoryInferServiceProvider).valueOrNull;
      if (service == null) {
        setState(() => _keepTipOnlyWithPill(hasPill));
        return;
      }
      final result = service.infer(_nameForInference(value));
      setState(() {
        _inferResult = result;
        _keepTipOnlyWithPill(hasPill);
      });
    } else {
      setState(() => _keepTipOnlyWithPill(hasPill));
    }
  }

  void _dismissCopies() {
    setState(() {
      _hint = _CopiesHint.dismissed;
      if (_forcedCategory == null) {
        final service = ref.read(categoryInferServiceProvider).valueOrNull;
        final text = _textController.text.trim();
        if (service != null && text.isNotEmpty) {
          _inferResult = service.infer(text);
        }
      }
    });
  }

  void _toggleForcedCategory(ItemCategory category) {
    setState(() {
      if (_forcedCategory == category) {
        _forcedCategory = null;
        if (_textController.text.trim().isNotEmpty) {
          final service = ref.read(categoryInferServiceProvider).valueOrNull;
          if (service != null) {
            _inferResult = service.infer(_textController.text.trim());
          }
        }
      } else {
        _forcedCategory = category;
      }
    });
  }

  CategoryPillState _computePillState(ItemCategory category) {
    if (_forcedCategory == category) return CategoryPillState.forced;
    if (_forcedCategory != null) return CategoryPillState.inactive;
    if (_inferResult?.category == category) return CategoryPillState.inferred;
    return CategoryPillState.inactive;
  }

  Future<void> _handleSubmit() async {
    final text = _textController.text.trim();
    if (!widget.enabled || text.isEmpty || _isSubmitting) return;

    final copies = _copies;
    final String name;
    final int quantity;
    if (copies != null) {
      name = _capitalizeAfterCount(text, copies.name);
      quantity = copies.copies;
    } else {
      name = text;
      quantity = 1;
    }

    setState(() => _isSubmitting = true);
    final onSubmittingChanged = widget.onSubmittingChanged;
    onSubmittingChanged?.call(true);

    final category =
        _forcedCategory ?? _inferResult?.category ?? ItemCategory.varie;

    final item = ItemModel(
      id: const Uuid().v4(),
      houseId: widget.houseId,
      name: name,
      category: category,
      quantity: quantity,
      spaceId: widget.currentSpaceId,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    try {
      await ref
          .read(itemNotifierProvider(widget.houseId).notifier)
          .addItem(item, categoryChosen: _forcedCategory != null);

      // Il campo è sparito mentre si salvava (un foglio chiuso a metà): se
      // ne perde solo l'aspetto, l'oggetto esiste e chi ascolta lo deve
      // sapere. Chi usa solo onItemCreated non viene chiamato a vista morta.
      if (!mounted) {
        widget.onItemSaved?.call(item);
        return;
      }
      _textController.clear();
      widget.onTextChanged?.call('');
      _forcedCategory = null;
      _inferResult = null;
      _hint = _CopiesHint.quiet;
      HapticFeedback.lightImpact();
      widget.onItemSaved?.call(item);
      widget.onItemCreated?.call(item);
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'errors.create_item_failed'.tr());
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
      onSubmittingChanged?.call(false);
    }
  }

  /// Con il numero davanti ("2 t-shirt nere") il formatter ha già guardato la
  /// cifra e non la lettera: il nome rimasto prende la maiuscola qui. Se il
  /// numero è in fondo il formatter ha già fatto il suo.
  String _capitalizeAfterCount(String original, String stripped) {
    if (!RegExp(r'^\d').hasMatch(original) || stripped.isEmpty) return stripped;
    final first = stripped.substring(0, 1);
    final upper = first.toUpperCase();
    if (upper == first || upper.length != first.length) return stripped;
    return upper + stripped.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasText = _textController.text.trim().isNotEmpty;
    final copies = _copies;

    // 1. Intercettiamo tasto Indietro (Android) e i tocchi fuori dal widget
    return PopScope(
      canPop: !_isExpanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isExpanded) {
          _focusNode.unfocus();
        }
      },
      child: TapRegion(
        groupId: rapidFireTapRegionGroup,
        onTapOutside: (event) {
          if (_focusNode.hasFocus) {
            _focusNode.unfocus();
          }
        },
        // 2. Colonna principale che "splitta" le categorie dall'input
        child: Column(
          mainAxisSize: MainAxisSize.min,
          // FORZA i figli a prendere tutta la larghezza disponibile!
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // --- BLOCCO 1: ROW DELLE CATEGORIE (Separate e fluttuanti) ---
            // Nessuna animazione legata al focus: la barra sale con la
            // tastiera, frame per frame, e le pillole ci sono o non ci sono.
            // Il wrapper stabile evita che il cambio focus + tip copie ricrei
            // il TextField durante l'invio.
            Padding(
              padding: EdgeInsets.only(
                bottom: _isExpanded ? context.spacingSm : 0,
              ),
              child: _isExpanded
                  ? SizedBox(
                      height: widget.height,
                      child: Row(
                        children: [
                          for (final category in ItemCategory.values) ...[
                            if (category != ItemCategory.values.first)
                              SizedBox(width: context.spacingXs),
                            Expanded(
                              child: CategoryPill(
                                category: category,
                                pillState: _computePillState(category),
                                onTap: () => _toggleForcedCategory(category),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),

            // --- BLOCCO 2: CONTAINER DELL'INPUT TEXT (Pillola indipendente) ---
            GestureDetector(
              onTap: () {
                if (!_focusNode.hasFocus) {
                  _focusNode.requestFocus();
                }
              },
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: AppMotion.medium,
                curve: AppMotion.emphasized,
                height: widget.height,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  // Bordo neutro: nella casa l'arancio è del bottone AI, la
                  // strada che vogliamo far prendere. Il campo resta
                  // riconoscibile per la forma e il segnaposto.
                  border: Border.all(color: colorScheme.outlineVariant),
                  // Mantiene perennemente la forma a pillola (metà altezza)
                  borderRadius: BorderRadius.circular(widget.height / 2),
                ),
                clipBehavior: Clip.antiAlias,
                // Gestione fluida del padding orizzontale
                padding: EdgeInsets.only(
                  left: context.spacingMd,
                  right: context.spacingXs,
                ),
                child: Row(
                  children: [
                    // TextField espanso al massimo (ora il testo andrà fino in fondo)
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        enabled: widget.enabled,
                        textCapitalization: TextCapitalization.sentences,
                        // Il campo resta a fuoco dopo ogni invio e la tastiera
                        // non rimette la maiuscola: la mette il formatter.
                        inputFormatters: const [FirstLetterFormatter()],
                        contextMenuBuilder: _buildContextMenu,
                        focusNode: _focusNode,
                        autofocus: false,
                        textAlignVertical: TextAlignVertical.center,
                        decoration: InputDecoration(
                          hintText:
                              widget.hintText ?? 'items.rapid_fire_hint'.tr(),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          // Nessun padding aggiuntivo, lo gestisce il Container padre
                          contentPadding: EdgeInsets.zero,
                          isDense: true,
                        ),
                        textInputAction: TextInputAction.done,
                        // Il campo resta attivo dopo l'invio: il rapid fire
                        // serve a scrivere più oggetti di fila (vedi "Aggiunti
                        // ora" nella pagina aggiungi). Si chiude con indietro o
                        // toccando fuori.
                        onEditingComplete: () {},
                        onSubmitted: (_) => _handleSubmit(),
                        onChanged: _handleTextChanged,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ),

                    // Pillola delle copie: tocca per toglierla.
                    if (copies != null)
                      Padding(
                        padding: EdgeInsets.only(right: context.spacingXs),
                        child: RapidFireCopiesPill(
                          copies: copies.copies,
                          onTap: _dismissCopies,
                        ),
                      ),

                    // Bottone Invia
                    RapidFireSubmitButton(
                      enabled: widget.enabled && hasText && !_isSubmitting,
                      onPressed: _handleSubmit,
                      isSubmitting: _isSubmitting,
                    ),
                  ],
                ),
              ),
            ),

            // --- BLOCCO 3: la riga che spiega le copie (solo la prima volta) ---
            if (_hint == _CopiesHint.tip && copies != null)
              Padding(
                padding: EdgeInsets.only(
                  top: context.spacingXs,
                  left: context.spacingMd,
                  right: context.spacingMd,
                ),
                child: Text(
                  'items.copies_tip'.tr(args: ['${copies.copies}']),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// La pillola delle copie (×N) del Rapid Fire.
enum _CopiesHint {
  /// Nessuna riga: le copie si leggono dal testo, se ci sono.
  quiet,

  /// La riga che spiega la pillola, mostrata la prima volta.
  tip,

  /// L'utente ha tolto la pillola: per questo testo le copie non contano.
  dismissed,
}
