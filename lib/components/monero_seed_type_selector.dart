import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:bearby/l10n/app_localizations.dart';
import 'package:bearby/state/app_state.dart';

/// Monero seed derivation variant selector matching Bearby's frosted-glass
/// segmented control design (`WordCountSelector`).
///
/// Derivation types:
/// - `1`: Polyseed (16 words, recommended modern Monero seed with birthday)
/// - `2`: Legacy (25 words, classic Monero mnemonic)
/// - `0`: BIP39 (12–24 words, multi-chain HD mnemonic)
class MoneroSeedTypeSelector extends StatelessWidget {
  final int selectedType;
  final ValueChanged<int> onTypeChanged;

  const MoneroSeedTypeSelector({
    super.key,
    required this.selectedType,
    required this.onTypeChanged,
  });

  static const List<int> _order = [1, 2, 0];

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<AppState>(context).currentTheme;
    final l10n = AppLocalizations.of(context)!;
    final labels = <int, String>{
      1: l10n.moneroSeedTypePolyseed,
      2: l10n.moneroSeedTypeLegacy,
      0: l10n.moneroSeedTypeBip39,
    };

    final idx = _order.indexOf(selectedType);
    final safeIdx = idx < 0 ? 0 : idx;
    final alignmentX = -1.0 + 2.0 * (safeIdx / (_order.length - 1));

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            color: theme.cardBackground.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: theme.modalBorder.withValues(alpha: 0.5),
              width: 1,
            ),
          ),
          child: Stack(
            children: [
              AnimatedAlign(
                alignment: Alignment(alignmentX, 0),
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                child: FractionallySizedBox(
                  widthFactor: 1 / _order.length,
                  child: Container(
                    margin: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: theme.primaryPurple,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              Row(
                children: _order.map((type) {
                  final isSelected = type == selectedType;
                  return Expanded(
                    child: GestureDetector(
                      key: ValueKey('monero_seed_type_$type'),
                      onTap: () => onTypeChanged(type),
                      behavior: HitTestBehavior.opaque,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 200),
                            style: theme.labelMedium.copyWith(
                              color: isSelected
                                  ? theme.buttonText
                                  : theme.textSecondary,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                            child: Text(
                              labels[type] ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
