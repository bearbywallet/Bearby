import 'package:bearby/config/eth_bridge.dart';
import 'package:bearby/l10n/app_localizations.dart';
import 'package:bearby/theme/app_theme.dart';
import 'package:flutter/material.dart';

Future<EthBridgeSource?> showEthBridgeDialog(
  BuildContext context,
  AppTheme theme,
) {
  var asset = 'ETH';
  EthBridgeSource? selected;
  return showDialog<EthBridgeSource>(
    context: context,
    // A second tap on Receive can land outside the opening dialog.
    barrierDismissible: false,
    builder: (context) {
      final strings = AppLocalizations.of(context)!;
      return StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          backgroundColor: theme.background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: theme.modalBorder),
          ),
          title: Text(
            strings.receiveEthBridgeTitle,
            style: theme.titleMedium.copyWith(color: theme.textPrimary),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                strings.receiveEthBridgeNotice,
                style: theme.bodyText2.copyWith(color: theme.textSecondary),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final symbol in const ['ETH', 'USDC'])
                    ChoiceChip(
                      label: Text(symbol),
                      selected: asset == symbol,
                      onSelected: (active) {
                        if (!active) return;
                        update(() {
                          asset = symbol;
                          selected = null;
                        });
                      },
                    ),
                ],
              ),
              for (final source
                  in EthBridgeSource.values.where((s) => s.asset == asset))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  selected: selected == source,
                  title: Text(
                    strings.receiveEthBridgeFrom(source.label),
                    style: theme.bodyLarge.copyWith(color: theme.textPrimary),
                  ),
                  trailing: Icon(
                    selected == source
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: selected == source
                        ? theme.textPrimary
                        : theme.textSecondary,
                  ),
                  onTap: () => update(() => selected = source),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                strings.receivePageAmountDialogCancel,
                style: theme.labelMedium.copyWith(color: theme.textSecondary),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: theme.primaryPurple,
                foregroundColor: theme.textPrimary,
                disabledBackgroundColor: theme.cardBackground,
                disabledForegroundColor: theme.textSecondary,
              ),
              onPressed: selected == null
                  ? null
                  : () => Navigator.pop(context, selected),
              child: Text(strings.receiveEthBridgeOpen),
            ),
          ],
        ),
      );
    },
  );
}
