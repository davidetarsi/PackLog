import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pack_log/shared/theme/app_spacing.dart';
import '../../houses/model/house_model.dart';
import '../../houses/providers/house_provider.dart';
import '../../spaces/model/space_model.dart';
import '../../spaces/providers/space_provider.dart';
import '../../../shared/constants/house_icons.dart';
import '../../../shared/constants/space_icons.dart';
import '../../../shared/helpers/design_system.dart';
import '../../../shared/widgets/ds_form_sheet.dart';
import '../../../shared/widgets/ds_group_header.dart';
import '../../../shared/widgets/ds_settings.dart';

class BulkMoveDestination {
  const BulkMoveDestination({
    required this.houseId,
    required this.houseDisplayName,
    this.spaceId,
  });

  final String houseId;
  final String houseDisplayName;
  final String? spaceId;
}

class BulkMoveSheet extends ConsumerStatefulWidget {
  const BulkMoveSheet({
    super.key,
    required this.itemCount,
    required this.sourceHouseId,
  });

  final int itemCount;
  final String sourceHouseId;

  static Future<BulkMoveDestination?> show(
    BuildContext context, {
    required int itemCount,
    required String sourceHouseId,
  }) {
    return showDsSheet<BulkMoveDestination>(
      context,
      builder: (_) =>
          BulkMoveSheet(itemCount: itemCount, sourceHouseId: sourceHouseId),
    );
  }

  @override
  ConsumerState<BulkMoveSheet> createState() => _BulkMoveSheetState();
}

class _BulkMoveSheetState extends ConsumerState<BulkMoveSheet> {
  /// Si sceglie, si caricano gli spazi di una casa o si è scelto: una cosa
  /// alla volta.
  _MovePhase _phase = const _Choosing();

  HouseModel? get _selectedHouse => _phase.house;
  bool get _isLoadingSpaces => _phase is _LoadingSpaces;
  bool get _isFinishing => _phase is _Finishing;

  Future<void> _selectHouse(HouseModel house) async {
    if (_isLoadingSpaces || _isFinishing) return;
    setState(() => _phase = _LoadingSpaces(house));
    await _loadSpaces(house);
  }

  Future<void> _loadSpaces(HouseModel house) async {
    try {
      final spaces = await ref.read(spaceNotifierProvider(house.id).future);
      if (!mounted) return;
      if (spaces.isEmpty) {
        _finish(house, null);
      } else {
        setState(() => _phase = _Choosing(house));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _phase = _Choosing(house));
    }
  }

  void _finish(HouseModel house, String? spaceId) {
    if (_isFinishing) return;
    _phase = _Finishing(house);
    Navigator.of(context).pop(
      BulkMoveDestination(
        houseId: house.id,
        houseDisplayName: house.displayName,
        spaceId: spaceId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final housesAsync = ref.watch(houseNotifierProvider);
    final spacesAsync = _selectedHouse != null
        ? ref.watch(spaceNotifierProvider(_selectedHouse!.id))
        : null;

    return DsFormSheet(
      title: 'items.bulk_move_sheet_title'.plural(
        widget.itemCount,
        args: [widget.itemCount.toString()],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          housesAsync.when(
            data: (allHouses) {
              final otherHouses = allHouses
                  .where((h) => h.id != widget.sourceHouseId)
                  .toList();
              // Con una sola casa non c'è dove spostare: senza dirlo il foglio
              // restava solo la testata, una carta vuota sopra la lista.
              if (otherHouses.isEmpty) {
                return DsEmptyState(
                  key: const Key('bulk_move_no_houses'),
                  icon: Icons.home_outlined,
                  title: 'items.bulk_move_no_houses'.tr(),
                  subtitle: 'items.bulk_move_no_houses_hint'.tr(),
                );
              }
              return DsSettingsGroup(
                children: [
                  for (final house in otherHouses)
                    DsSettingsRow(
                      leading: Icon(
                        HouseIcons.getIcon(house.iconName),
                        color: _selectedHouse?.id == house.id
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                      label: house.displayName,
                      trailing:
                          _isLoadingSpaces && _selectedHouse?.id == house.id
                          ? SizedBox.square(
                              dimension: context.spacingLg,
                              child: const CircularProgressIndicator(),
                            )
                          : null,
                      enabled: !_isLoadingSpaces,
                      onTap: _isLoadingSpaces
                          ? null
                          : () => _selectHouse(house),
                    ),
                ],
              );
            },
            loading: () => Padding(
              padding: EdgeInsets.all(context.spacingMd),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, _) => DsErrorState(
              error: error,
              title: 'errors.load_houses'.tr(),
              onRetry: () => ref.invalidate(houseNotifierProvider),
            ),
          ),
          if (_selectedHouse != null && spacesAsync != null)
            _buildSpaceSection(_selectedHouse!, spacesAsync),
        ],
      ),
    );
  }

  Widget _buildSpaceSection(
    HouseModel house,
    AsyncValue<List<SpaceModel>> spacesAsync,
  ) {
    final cs = Theme.of(context).colorScheme;

    return spacesAsync.when(
      data: (spaces) {
        if (spaces.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DsGroupHeader(label: 'spaces.title'.tr()),
            DsSettingsGroup(
              children: [
                DsSettingsRow(
                  leading: Icon(Icons.inventory_2, color: cs.onSurfaceVariant),
                  label: 'spaces.default'.tr(),
                  enabled: !_isLoadingSpaces && !_isFinishing,
                  onTap: _isLoadingSpaces || _isFinishing
                      ? null
                      : () => _finish(house, null),
                ),
                for (final s in spaces)
                  DsSettingsRow(
                    leading: Icon(
                      SpaceIcons.getIcon(s.iconName ?? 'meeting_room'),
                      color: cs.onSurfaceVariant,
                    ),
                    label: s.name,
                    enabled: !_isLoadingSpaces && !_isFinishing,
                    onTap: _isLoadingSpaces || _isFinishing
                        ? null
                        : () => _finish(house, s.id),
                  ),
              ],
            ),
          ],
        );
      },
      loading: () => Padding(
        padding: EdgeInsets.all(context.spacingMd),
        child: const Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => DsErrorState(
        error: error,
        title: 'storage.load_failed'.tr(),
        onRetry: _isLoadingSpaces ? () {} : () => _retrySpaces(house),
      ),
    );
  }

  Future<void> _retrySpaces(HouseModel house) async {
    if (_isLoadingSpaces || _isFinishing) return;
    setState(() => _phase = _LoadingSpaces(house));
    ref.invalidate(spaceNotifierProvider(house.id));
    await _loadSpaces(house);
  }
}

/// Le fasi del foglio. Caricare gli spazi e chiudere hanno sempre una casa.
sealed class _MovePhase {
  const _MovePhase();

  HouseModel? get house;
}

/// Si sceglie: nessuna casa ancora, oppure gli spazi (o il loro errore) di
/// [house].
final class _Choosing extends _MovePhase {
  const _Choosing([this.house]);

  @override
  final HouseModel? house;
}

final class _LoadingSpaces extends _MovePhase {
  const _LoadingSpaces(this.house);

  @override
  final HouseModel house;
}

/// Scelta fatta, il foglio si sta chiudendo: nessun altro tocco conta.
final class _Finishing extends _MovePhase {
  const _Finishing(this.house);

  @override
  final HouseModel house;
}
