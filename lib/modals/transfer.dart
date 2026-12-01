import 'package:bearby/components/app_icon.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:bearby/components/gas_eip1559.dart';
import 'package:bearby/components/glass_message.dart';
import 'package:bearby/components/smart_input.dart';
import 'package:bearby/components/token_avatar.dart';
import 'package:bearby/components/swipe_button.dart';
import 'package:bearby/components/token_transfer_amount.dart';
import 'package:bearby/components/transaction_amount_display.dart';
import 'package:bearby/ledger/ledger_connector.dart';
import 'package:bearby/ledger/models/discovered_device.dart';
import 'package:bearby/mixins/adaptive_size.dart';
import 'package:bearby/mixins/amount.dart';
import 'package:bearby/mixins/gas_eip1559.dart';
import 'package:bearby/mixins/wallet_type.dart';
import 'package:bearby/modals/edit_gas_dialog.dart';
import 'package:bearby/src/rust/api/transaction.dart';
import 'package:bearby/src/rust/models/ftoken.dart';
import 'package:bearby/src/rust/models/gas.dart';
import 'package:bearby/src/rust/models/connection.dart';
import 'package:bearby/src/rust/models/transactions/base_token.dart';
import 'package:bearby/src/rust/models/transactions/history.dart';
import 'package:bearby/src/rust/models/transactions/request.dart';
import 'package:bearby/state/app_state.dart';
import 'package:bearby/l10n/app_localizations.dart';
import 'package:bearby/utils/utils.dart';

void showConfirmTransactionModal({
  required BuildContext context,
  required TransactionRequestInfo tx,
  required String to,
  required String amount,
  required FTokenInfo token,
  ColorsInfo? colors,
  BigInt? accountIndex,
  required Function(HistoricalTransactionInfo) onConfirm,
  VoidCallback? onDismiss,
}) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    enableDrag: true,
    isDismissible: true,
    useSafeArea: true,
    barrierColor: Colors.black54,
    builder: (context) => _ConfirmTransactionContent(
      tx: tx,
      token: token,
      amount: amount,
      to: to,
      colors: colors,
      accountIndex: accountIndex,
      onConfirm: (tx) {
        onConfirm(tx);
        if (onDismiss != null) {
          onDismiss();
        }
      },
    ),
  ).then((_) {
    if (onDismiss != null) {
      onDismiss();
    }
  });
}

class _ConfirmTransactionContent extends StatefulWidget {
  final TransactionRequestInfo tx;
  final String to;
  final FTokenInfo token;
  final String amount;
  final ColorsInfo? colors;
  final BigInt? accountIndex;
  final Function(HistoricalTransactionInfo) onConfirm;

  const _ConfirmTransactionContent({
    required this.tx,
    required this.amount,
    required this.to,
    required this.token,
    this.colors,
    this.accountIndex,
    required this.onConfirm,
  });

  @override
  State<_ConfirmTransactionContent> createState() =>
      _ConfirmTransactionContentState();
}

class _ConfirmTransactionContentState
    extends State<_ConfirmTransactionContent> {
  late final bool _isLedgerWallet;
  final _passwordController = TextEditingController();
  final _passwordInputKey = GlobalKey<SmartInputState>();

  RequiredTxParamsInfo? _txParamsInfo;
  late TransactionRequestInfo _currentTx;
  GasFeeOption _userSelectedOption = GasFeeOption.market;
  bool _loading = false;
  String? _error;
  bool _obscurePassword = true;
  Timer? _timerPooling;
  Timer? _scanTimeout;

  bool get isEVM => widget.tx.evm != null;
  bool get isScilla => widget.tx.scilla != null;
  bool get isBTC => widget.tx.btc != null;
  bool get isTron => widget.tx.tron != null;
  bool get isSolana => widget.tx.solana != null;
  bool get isMonero => widget.tx.monero != null;

  BigInt get _signAccountIndex =>
      widget.accountIndex ??
      context.read<AppState>().wallet?.selectedAccount ??
      BigInt.zero;

  BigInt _getValueForOption(GasFeeOption option, RequiredTxParamsInfo params) {
    switch (option) {
      case GasFeeOption.low:
        return BigInt.parse(params.slow);
      case GasFeeOption.market:
        return BigInt.parse(params.market);
      case GasFeeOption.aggressive:
        return BigInt.parse(params.fast);
    }
  }

  BigInt _calculateCurrentFee() {
    final params = _txParamsInfo;
    if (params == null) return BigInt.zero;

    final current = BigInt.parse(params.current);

    if (current == BigInt.zero) {
      return BigInt.zero;
    }

    if (isBTC || isTron || isMonero) {
      return current;
    }

    final gasLimit = params.txEstimateGas;
    if (gasLimit == BigInt.zero) {
      return BigInt.zero;
    }

    return gasLimit * current;
  }

  @override
  void initState() {
    super.initState();
    final appState = context.read<AppState>();
    _currentTx = widget.tx;
    _userSelectedOption = appState.selectedGasOption;
    _initGasPolling();
    final wallet = appState.selectedWallet >= 0
        ? appState.wallets.elementAtOrNull(appState.selectedWallet)
        : null;
    _isLedgerWallet =
        wallet?.walletType.contains(WalletType.ledger.name) ?? false;

    if (_isLedgerWallet) {
      appState.ledgerViewController.scanAndAutoConnect().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _passwordController.dispose();
    _timerPooling?.cancel();
    _scanTimeout?.cancel();

    if (_isLedgerWallet && context.mounted) {
      final appState = context.read<AppState>();
      appState.ledgerViewController.stopScan();
    }

    super.dispose();
  }

  bool get _isDisabled {
    final params = _txParamsInfo;
    if (params == null) return true;
    if (widget.tx.tron != null) return false;
    if (isMonero) {
      final fee = BigInt.tryParse(params.current) ?? BigInt.zero;
      return fee == BigInt.zero || _loading;
    }

    return (params.gasPrice == BigInt.zero &&
            params.maxPriorityFee == BigInt.zero &&
            params.txEstimateGas == BigInt.zero) ||
        _loading;
  }

  Future<void> _onDeviceLedgerOpen(DiscoveredDevice device) async {
    final appState = context.read<AppState>();
    await appState.ledgerViewController.open(device);
    if (!mounted) return;
    setState(() {});
  }

  void _initGasPolling() {
    _fetchGasFee(true);
    int diffBlockTime = 10;

    if (diffBlockTime < 2) {
      diffBlockTime = 2;
    }

    _timerPooling = Timer.periodic(
        Duration(seconds: diffBlockTime), (_) => _fetchGasFee(false));
  }

  Future<void> _fetchGasFee(bool initial) async {
    if (!mounted) return;
    final appState = context.read<AppState>();
    try {
      if (initial) _error = null;
      final gas = await caclGasFee(
        params: _currentTx,
        walletIndex: appState.selectedWalletIndex,
        accountIndex: _signAccountIndex,
      );

      if (!mounted) return;

      final selectedValue = _getValueForOption(_userSelectedOption, gas);
      final updatedGas = RequiredTxParamsInfo(
        gasPrice: gas.gasPrice,
        maxPriorityFee: gas.maxPriorityFee,
        feeHistory: gas.feeHistory,
        txEstimateGas: gas.txEstimateGas,
        blobBaseFee: gas.blobBaseFee,
        nonce: gas.nonce,
        slow: gas.slow,
        market: gas.market,
        fast: gas.fast,
        current: selectedValue.toString(),
      );

      await _updateTxParams(updatedGas);
    } catch (e) {
      debugPrint('Gas fee error: $e');
      if (initial && mounted) {
        setState(() => _error = e.toString());
      }
    }
  }

  Future<void> _updateTxParams(RequiredTxParamsInfo params) async {
    if (!mounted) return;

    try {
      final appState = context.read<AppState>();
      final balance = widget.token.balances[appState.accountBalanceKey] ?? '-';

      final updatedTx = await updateTxWithParams(
        tx: _currentTx,
        params: params,
        balance: balance,
        chainHash: widget.token.chainHash,
      );

      if (!mounted) return;

      setState(() {
        _txParamsInfo = params;
        _currentTx = updatedTx;
      });
    } catch (e) {
      debugPrint('Update tx params error: $e');
      if (mounted) {
        setState(() => _error = e.toString());
      }
    }
  }

  Future<HistoricalTransactionInfo?> _signAndSendLedger(
    AppState appState,
    TransactionRequestInfo tx,
  ) async {
    final accountIndex = _signAccountIndex.toInt();
    final sig = await appState.ledgerViewController.signTransaction(
      transaction: tx,
      walletIndex: appState.selectedWallet,
      accountIndex: accountIndex,
      account: appState.account!,
      bipPurpose: appState.wallet!.bip,
    );

    final bip86Xpub = tx.btc != null
        ? await appState.ledgerViewController
            .getBtcBip86Xpub(accountIndex: accountIndex)
        : null;

    return await sendSignedTransactions(
      tx: tx,
      sig: sig,
      walletIndex: appState.selectedWallet,
      accountIndex: accountIndex,
      btcRotateXpub: bip86Xpub,
    );
  }

  Future<HistoricalTransactionInfo?> _signAndSend(
    AppState appState,
    TransactionRequestInfo tx,
  ) async {
    final wallet = appState.wallet!;
    final walletIndex = appState.selectedWalletIndex;
    final accountIndex = _signAccountIndex;
    HistoricalTransactionInfo history;

    if (wallet.authType != "none") {
      history = await signSendTransactions(
        walletIndex: walletIndex,
        accountIndex: accountIndex,
        tx: tx,
      );
    } else {
      history = await signSendTransactions(
        walletIndex: walletIndex,
        accountIndex: accountIndex,
        tx: tx,
        password: _passwordController.text,
      );
    }

    await appState.syncData();

    return history;
  }

  Color? _parseColor(String? colorString) {
    if (colorString == null) return null;
    try {
      return Color(int.parse(colorString.replaceFirst('#', '0xff')));
    } catch (e) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final theme = appState.currentTheme;
    final l10n = AppLocalizations.of(context)!;

    final backgroundColor =
        _parseColor(widget.colors?.background) ?? theme.cardBackground;
    final primaryColor =
        _parseColor(widget.colors?.primary) ?? theme.primaryPurple;
    final secondaryColor = _parseColor(widget.colors?.secondary) ??
        theme.textSecondary.withValues(alpha: 0.5);
    final textColor = _parseColor(widget.colors?.text) ?? theme.textSecondary;

    final adaptivePadding = AdaptiveSize.getAdaptivePadding(context, 16);

    return Container(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: theme.modalBorder, width: 2),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: theme.modalBorder,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isLedgerWallet) ...[
                      Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: adaptivePadding),
                        child: LedgerConnector(
                          controller: appState.ledgerViewController,
                          onOpen: _onDeviceLedgerOpen,
                        ),
                      ),
                    ],
                    if (_error != null)
                      Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: adaptivePadding),
                        child: GlassMessage(
                          message: _error!,
                          type: GlassMessageType.error,
                          onDismiss: () => setState(() => _error = null),
                        ),
                      ),
                    _buildTokenLogo(appState, primaryColor),
                    const SizedBox(height: 4),
                    _buildTransferDetails(appState, textColor, secondaryColor),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        children: [
                          GasEIP1559(
                            timeDiffBlock:
                                appState.chain?.diffBlockTime.toInt() ?? 10,
                            txParamsInfo: _txParamsInfo,
                            isFeeFixed: isBTC || isTron || isSolana || isMonero,
                            isBTC: isBTC || isMonero,
                            disabled: _isDisabled,
                            onGasOptionChanged: (option, selectedValue) async {
                              final currentParams = _txParamsInfo;
                              if (currentParams == null) return;

                              setState(() => _userSelectedOption = option);
                              final updatedParams = RequiredTxParamsInfo(
                                gasPrice: currentParams.gasPrice,
                                maxPriorityFee: currentParams.maxPriorityFee,
                                feeHistory: currentParams.feeHistory,
                                txEstimateGas: currentParams.txEstimateGas,
                                blobBaseFee: currentParams.blobBaseFee,
                                nonce: currentParams.nonce,
                                slow: currentParams.slow,
                                market: currentParams.market,
                                fast: currentParams.fast,
                                current: selectedValue.toString(),
                              );
                              await _updateTxParams(updatedParams);
                            },
                            primaryColor: primaryColor,
                            textColor: textColor,
                            secondaryColor: secondaryColor,
                          ),
                          if (!isBTC && !isSolana && !isTron && !isMonero)
                            Align(
                              alignment: Alignment.centerRight,
                              child: InkWell(
                                splashFactory: NoSplash.splashFactory,
                                highlightColor: Colors.transparent,
                                onTap: () {
                                  final currentParams = _txParamsInfo;
                                  if (currentParams == null) return;

                                  showDialog<void>(
                                    context: context,
                                    barrierDismissible: false,
                                    builder: (context) => EditGasDialog(
                                      txParamsInfo: currentParams,
                                      initialGasPrice: currentParams.gasPrice,
                                      initialNonce: currentParams.nonce,
                                      initialMaxPriorityFee:
                                          currentParams.maxPriorityFee,
                                      data: widget.tx.evm?.data != null
                                          ? bytesToHex(widget.tx.evm!.data!)
                                          : null,
                                      initialGasLimit:
                                          currentParams.txEstimateGas,
                                      onSave: (
                                        gasPrice,
                                        maxPriorityFee,
                                        gasLimit,
                                        nonce,
                                      ) async {
                                        if (!mounted) return;

                                        final params = _txParamsInfo;
                                        if (params == null) return;

                                        final updatedParams =
                                            RequiredTxParamsInfo(
                                          gasPrice: gasPrice,
                                          maxPriorityFee: maxPriorityFee,
                                          feeHistory: params.feeHistory,
                                          txEstimateGas: gasLimit,
                                          blobBaseFee: params.blobBaseFee,
                                          nonce: nonce,
                                          slow: params.slow,
                                          market: params.market,
                                          fast: params.fast,
                                          current: params.current,
                                        );

                                        await _updateTxParams(updatedParams);
                                      },
                                      primaryColor: primaryColor,
                                      textColor: textColor,
                                      secondaryColor: secondaryColor,
                                    ),
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                      top: 8, right: 8, bottom: 8),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      AppIconView(
                                        icon: AppIcon.edit,
                                        size: 16,
                                        color: theme.warning,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        l10n.confirmTransactionAdvancedGasButtonText,
                                        style: theme.labelMedium.copyWith(
                                          color: theme.warning,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (appState.wallet!.authType == "none" && !_isLedgerWallet)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: SmartInput(
                          key: _passwordInputKey,
                          controller: _passwordController,
                          hint: l10n.confirmTransactionContentPasswordHint,
                          fontSize: 18,
                          height: 56,
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          focusedBorderColor: primaryColor,
                          disabled: _isDisabled,
                          obscureText: _obscurePassword,
                          rightIcon: AppIconState.passwordVisibility(
                              obscured: _obscurePassword),
                          onRightIconTap: () => setState(
                              () => _obscurePassword = !_obscurePassword),
                          textColor: textColor,
                        ),
                      )
                    else
                      const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: SwipeButton(
                        text: _error != null
                            ? l10n.confirmTransactionContentUnableToConfirm
                            : l10n.confirmTransactionContentConfirm,
                        disabled: _isDisabled ||
                            (_isLedgerWallet &&
                                appState.ledgerViewController
                                        .connectedTransport ==
                                    null),
                        onSwipeComplete: () async {
                          setState(() => _loading = true);
                          try {
                            HistoricalTransactionInfo? sendedTx;

                            if (_isLedgerWallet) {
                              sendedTx = await _signAndSendLedger(
                                  appState, _currentTx);
                            } else {
                              sendedTx =
                                  await _signAndSend(appState, _currentTx);
                            }

                            if (mounted && sendedTx != null) {
                              widget.onConfirm(sendedTx);
                            }
                          } catch (e) {
                            debugPrint("send tx err: $e");
                            setState(() => _error = e.toString());
                          } finally {
                            setState(() => _loading = false);
                          }
                        },
                      ),
                    ),
                    SizedBox(
                        height: MediaQuery.viewInsetsOf(context).bottom > 0
                            ? 16
                            : 32),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTokenLogo(AppState state, Color primaryColor) {
    return TokenAvatar(
      token: widget.token,
      size: 54,
      appState: state,
      showNetworkBadge: false,
      iconUrl: widget.tx.metadata.icon,
      borderColor: primaryColor.withValues(alpha: 0.1),
      borderWidth: 2,
      fit: BoxFit.contain,
    );
  }

  Widget _buildTransferDetails(
      AppState appState, Color textColor, Color secondaryColor) {
    try {
      // outToken: destination token set by the exchange (e.g. BNB for BTC→BNB swap).
      // null for plain sends.
      final outToken = widget.tx.metadata.tokenInfo;

      // For BTC transactions, always use the native BTC token for formatting
      // satoshi amounts inside TokenTransferInfo. Using the output token's
      // decimals (e.g. 18 for BNB) would make sats appear as ~0.
      final nativeToken = BaseTokenInfo(
          value: '',
          symbol: widget.token.symbol,
          decimals: widget.token.decimals);

      final signer = appState.account ??
          (throw Exception(AppLocalizations.of(context)!
              .confirmTransactionContentNoActiveAccount));

      final isBtc = widget.tx.btc != null;

      // For non-BTC txs keep existing behaviour: prefer outToken for display.
      final displayToken = isBtc ? nativeToken : (outToken ?? nativeToken);

      final amount =
          toDecimalsWei(widget.amount.toString(), displayToken.decimals);
      final balance = BigInt.tryParse(
              widget.token.balances[appState.accountBalanceKey] ?? '-') ??
          BigInt.zero;

      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (!isBtc) ...[
              TransactionAmountDisplay(
                amount: amount,
                fee: _calculateCurrentFee(),
                token: widget.token,
                balance: balance,
                textColor: textColor,
              ),
              const SizedBox(height: 16),
            ],
            TokenTransferInfo(
              tx: widget.tx,
              token: displayToken,
              fromAddress: signer.addr,
              fromName: signer.name,
              toAddress: widget.to,
              textColor: textColor,
              secondaryColor: secondaryColor,
            ),
            if (isBtc && outToken != null) ...[
              const SizedBox(height: 12),
              _buildSwapReceive(appState, outToken, textColor, secondaryColor),
            ],
          ],
        ),
      );
    } catch (e) {
      debugPrint('Transfer details error: $e');
      return const SizedBox.shrink();
    }
  }

  Widget _buildSwapReceive(AppState appState, BaseTokenInfo outToken,
      Color textColor, Color secondaryColor) {
    final l10n = AppLocalizations.of(context)!;
    final theme = appState.currentTheme;

    final outAmount = BigInt.tryParse(outToken.value) ?? BigInt.zero;
    final double rate = appState.wallet?.tokens
            .where((t) => t.symbol == outToken.symbol)
            .map((t) => t.rate)
            .firstOrNull ??
        0.0;
    final (formatted, _) = formatingAmount(
      amount: outAmount,
      symbol: outToken.symbol,
      decimals: outToken.decimals,
      rate: rate,
      appState: appState,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.background.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.modalBorder.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            l10n.exchangePageGet,
            style: theme.bodyText2.copyWith(color: secondaryColor),
          ),
          Text(
            formatted,
            style: theme.bodyText2
                .copyWith(color: textColor, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
