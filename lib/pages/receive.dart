import 'package:bearby/components/app_icon.dart';
import 'dart:io';

import 'package:bearby/components/chunked_address_text.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:bearby/components/async_qrcode.dart';
import 'package:bearby/components/custom_app_bar.dart';
import 'package:bearby/components/smart_input.dart';
import 'package:bearby/components/tile_button.dart';
import 'package:bearby/config/eth_bridge.dart';
import 'package:bearby/config/web3_constants.dart';
import 'package:bearby/mixins/adaptive_size.dart';
import 'package:bearby/components/token_avatar.dart';
import 'package:bearby/mixins/qrcode.dart';
import 'package:bearby/mixins/status_bar.dart';
import 'package:bearby/modals/btc_addresses_modal.dart';
import 'package:bearby/modals/eth_bridge.dart';
import 'package:bearby/modals/select_token.dart';
import 'package:bearby/pages/browser_page.dart';
import 'package:bearby/src/rust/api/qrcode.dart';
import 'package:bearby/src/rust/api/wallet.dart';
import 'package:bearby/src/rust/models/btc_chain.dart';
import 'package:bearby/src/rust/models/ftoken.dart';
import 'package:bearby/src/rust/models/provider.dart';
import 'package:bearby/src/rust/models/qrcode.dart';
import 'package:bearby/state/app_state.dart';
import 'package:bearby/theme/app_theme.dart';
import 'package:bearby/l10n/app_localizations.dart';

class ReceivePage extends StatefulWidget {
  const ReceivePage({super.key});

  @override
  State<ReceivePage> createState() => _ReceivePageState();
}

class _ReceivePageState extends State<ReceivePage> {
  EthBridgeSource? _bridge;

  @override
  Widget build(BuildContext context) {
    // Switching the source network during a review must keep the browser open.
    if (_bridge != null) return BrowserPage(bridge: _bridge);

    // Reset the QR, copy action and pending confirmation together when
    // the receiving account or network changes.
    final recipient = context.select(
      (AppState state) => (state.chain?.chainHash, state.account?.addr),
    );
    return _ReceiveForm(
      key: ValueKey(recipient),
      onBridge: (source) => setState(() => _bridge = source),
    );
  }
}

class _ReceiveForm extends StatefulWidget {
  const _ReceiveForm({super.key, required this.onBridge});

  final ValueChanged<EthBridgeSource> onBridge;

  @override
  State<_ReceiveForm> createState() => _ReceiveFormState();
}

class _ReceiveFormState extends State<_ReceiveForm> with StatusBarMixin {
  bool isCopied = false;
  bool isPressedToken = false;
  int selectedToken = 0;
  String amount = "0";
  String? legacyAddress;
  bool useLegacyAddress = false;
  String? btcCurrentAddress;
  String? selectedBtcAddress;

  final TextEditingController _accountNameController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final appState = Provider.of<AppState>(context, listen: false);
    final chain = appState.chain;
    final wallet = appState.wallet;

    _amountController.text = amount;
    _accountNameController.text = appState.account?.name ?? "";

    if (chain?.slip44 == kZilliqaSlip44 && wallet != null) {
      zilliqaGetNFormat(
        walletIndex: appState.selectedWalletIndex,
        accountIndex: wallet.selectedAccount,
      ).then((addr) {
        if (!mounted) return;
        setState(() {
          legacyAddress = addr;
        });
      });
    }

    if (chain?.slip44 == kBitcoinlip44 && wallet != null) {
      _loadBtcCurrentAddress();
    }
  }

  Future<void> _loadBtcCurrentAddress() async {
    final appState = context.read<AppState>();
    final wallet = appState.wallet;
    final chain = appState.chain;
    final walletIndex = appState.selectedWalletIndexOrNull;

    if (wallet == null || chain == null || walletIndex == null) return;

    try {
      final Map<int, AddressChainInfo> chains = await getBtcAddresses(
        walletIndex: walletIndex,
        accountIndex: wallet.selectedAccount,
        chainHash: chain.chainHash,
      );
      if (!mounted) return;
      setState(() {
        btcCurrentAddress = _firstUnusedSegwit(chains);
      });
    } catch (e) {
      debugPrint('error loading btc current address: $e');
      if (!mounted) return;
      setState(() => btcCurrentAddress = null);
    }
  }

  String? _firstUnusedSegwit(Map<int, AddressChainInfo> chains) {
    final AddressChainInfo? segwit = chains[2];
    if (segwit == null) return null;
    for (final BtcAddressEntryInfo entry in segwit.external_) {
      if (entry.history.isEmpty) return entry.address;
    }
    return null;
  }

  @override
  void dispose() {
    _amountController.dispose();
    _accountNameController.dispose();
    super.dispose();
  }

  Future<void> handleCopy(String address) async {
    try {
      await Clipboard.setData(ClipboardData(text: address));
      if (!mounted) return;
      setState(() {
        isCopied = true;
      });
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      setState(() {
        isCopied = false;
      });
    } catch (e) {
      debugPrint('error copying receive address: $e');
    }
  }

  void handlePressedChanged(bool pressed) {
    setState(() {
      isPressedToken = pressed;
    });
  }

  void handleSelectToken() {
    showTokenSelectModal(
      context: context,
      onTokenSelected: (index) {
        setState(() {
          selectedToken = index;
        });
      },
    );
  }

  Future<void> handleShare(
    FTokenInfo token,
    String addr,
    AppTheme theme,
    NetworkConfigInfo chain,
  ) async {
    QrConfigInfo config = QrConfigInfo(
      size: 600,
      gapless: false,
      color: theme.primaryPurple.toARGB32(),
      eyeShape: EyeShape.circle.value,
      dataModuleShape: DataModuleShape.circle.value,
    );
    String data = generateCryptoUrl(
      address: addr,
      chain: chain.shortName,
      token: token.addr,
      amount: amount,
    );

    try {
      final pngBytes = await genPngQrcode(data: data, config: config);
      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/qrcode.png');
      await tempFile.writeAsBytes(pngBytes);
      final xFile = XFile(tempFile.path, mimeType: 'image/png');
      await SharePlus.instance.share(
        ShareParams(
          files: [xFile],
          text: '$addr, amount: $amount',
        ),
      );
      await tempFile.delete();
    } catch (e) {
      debugPrint("error share: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context, listen: false);
    final theme = appState.currentTheme;
    final adaptivePadding = AdaptiveSize.getAdaptivePadding(context, 16);
    final chain = appState.chain;
    final wallet = appState.wallet;
    final account = appState.account;
    final token = wallet?.tokens.elementAtOrNull(selectedToken);
    final currentAddress = useLegacyAddress
        ? legacyAddress ?? account?.addr ?? ''
        : chain?.slip44 == kBitcoinlip44
            ? selectedBtcAddress ??
                btcCurrentAddress ??
                account?.addr ??
                ''
            : account?.addr ?? '';
    final l10n = AppLocalizations.of(context);

    if (chain == null ||
        wallet == null ||
        account == null ||
        token == null ||
        l10n == null) {
      return Scaffold(
        backgroundColor: theme.background,
        appBar: AppBar(
          elevation: 0,
          backgroundColor: Colors.transparent,
          automaticallyImplyLeading: false,
          toolbarHeight: 0,
          systemOverlayStyle: getSystemUiOverlayStyle(context),
        ),
        body: const SafeArea(child: SizedBox.shrink()),
      );
    }

    final showBridge = (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS) &&
        canBridgeToEthereum(chain, token, account);
    bool sameDestination() {
      final current = appState.wallet?.tokens.elementAtOrNull(selectedToken);
      final activeChain = appState.chain;
      final activeAccount = appState.account;
      return current != null &&
          activeChain != null &&
          activeAccount != null &&
          activeChain.chainHash == chain.chainHash &&
          activeAccount.addr == account.addr &&
          canBridgeToEthereum(activeChain, current, activeAccount);
    }

    return Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        toolbarHeight: 0,
        systemOverlayStyle: getSystemUiOverlayStyle(context),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: adaptivePadding),
                  child: CustomAppBar(
                    title: l10n.receivePageTitle,
                    onBackPressed: () => Navigator.pop(context),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: adaptivePadding),
                      child: Column(
                        children: [
                          Container(
                            width: double.infinity,
                            constraints: const BoxConstraints(maxWidth: 400),
                            child: Column(
                              children: [
                                Container(
                                  margin: EdgeInsets.symmetric(
                                      vertical: adaptivePadding),
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: theme.warning.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      AppIconView(
                                        icon: AppIcon.warning,
                                        size: 24,
                                        color: theme.warning,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          chain.slip44 == kBitcoinlip44
                                              ? l10n
                                                  .receivePageBitcoinAddressRotationWarning
                                              : l10n.receivePageWarning(
                                                  chain.name,
                                                  token.symbol,
                                                ),
                                          style: theme.bodyText2.copyWith(
                                            color: theme.warning,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  width: double.infinity,
                                  padding: EdgeInsets.all(adaptivePadding),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: theme.modalBorder,
                                      width: 1,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _buildTokenSelector(appState, token),
                                      const SizedBox(height: 24),
                                      if (appState.account != null)
                                        GestureDetector(
                                          onTap: () =>
                                              handleCopy(currentAddress),
                                          child: SizedBox(
                                            width: 220,
                                            height: 220,
                                            child: Stack(
                                              alignment: Alignment.center,
                                              children: [
                                                AsyncQRcode(
                                                  data: generateCryptoUrl(
                                                    address: currentAddress,
                                                    chain: chain.shortName,
                                                    token: token.addr,
                                                    amount: amount,
                                                  ),
                                                  color: theme.primaryPurple,
                                                  size: 220,
                                                  fit: BoxFit.contain,
                                                ),
                                                AnimatedOpacity(
                                                  opacity: isCopied ? 1.0 : 0.0,
                                                  duration: const Duration(
                                                      milliseconds: 150),
                                                  child: Container(
                                                    width: 64,
                                                    height: 64,
                                                    decoration: BoxDecoration(
                                                      color: theme.background
                                                          .withValues(
                                                              alpha: 0.9),
                                                      shape: BoxShape.circle,
                                                    ),
                                                    child: AppIconView(
                                                      icon: AppIcon.check,
                                                      size: 36,
                                                      color: theme.success,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      const SizedBox(height: 16),
                                      GestureDetector(
                                        onTap: () => handleCopy(currentAddress),
                                        child: ChunkedAddressText(
                                          address: currentAddress,
                                          primaryColor: theme.textPrimary,
                                          secondaryColor: theme.textSecondary,
                                          style: theme.labelSmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 16),
                                SmartInput(
                                  controller: _accountNameController,
                                  hint: l10n.receivePageAccountNameHint,
                                  onSubmitted: (_) async {
                                    if (_accountNameController
                                        .text.isNotEmpty) {
                                      await changeAccountName(
                                        walletIndex: BigInt.from(
                                            appState.selectedWallet),
                                        accountIndex: wallet.selectedAccount,
                                        newName: _accountNameController.text,
                                      );
                                      await appState.syncData();
                                    }
                                  },
                                  height: 50,
                                  rightIcon: AppIcon.edit,
                                  borderColor: theme.cardBackground,
                                  focusedBorderColor: theme.primaryPurple,
                                  fontSize: 14,
                                ),
                                const SizedBox(height: 16),
                                _buildActionButtons(
                                    theme, chain, context, currentAddress),
                                if (showBridge)
                                  TextButton(
                                    onPressed: () async {
                                      final source = await showEthBridgeDialog(
                                          context, theme);
                                      if (mounted &&
                                          source != null &&
                                          sameDestination()) {
                                        widget.onBridge(source);
                                      }
                                    },
                                    child: Text(
                                      l10n.receiveEthBridgeTitle,
                                      style: theme.labelLarge.copyWith(
                                          color: theme.textPrimary),
                                    ),
                                  ),
                              ],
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
        ),
      ),
    );
  }

  Widget _buildTokenSelector(AppState appState, FTokenInfo token) {
    final theme = appState.currentTheme;

    return GestureDetector(
      onTapDown: (_) => handlePressedChanged(true),
      onTapUp: (_) => handlePressedChanged(false),
      onTapCancel: () => handlePressedChanged(false),
      onTap: handleSelectToken,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: isPressedToken ? 0.6 : 1.0,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: const BoxDecoration(shape: BoxShape.circle),
              child: Center(
                child: TokenAvatar(
                  token: token,
                  size: 32,
                  appState: appState,
                  showNetworkBadge: false,
                  showBorder: false,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              token.name,
              style: theme.labelSmall.copyWith(
                color: theme.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 2),
            Text(
              "(${token.symbol})",
              style: theme.titleSmall.copyWith(
                color: theme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons(
    AppTheme theme,
    NetworkConfigInfo chain,
    BuildContext context,
    String currentAddress,
  ) {
    final appState = Provider.of<AppState>(context, listen: false);
    final token = appState.wallet?.tokens.elementAtOrNull(selectedToken);
    final account = appState.account;

    if (token == null) {
      return const SizedBox.shrink();
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        TileButton(
          icon: AppIconView(
            icon: isCopied ? AppIcon.check : AppIcon.copy,
            size: 24,
            color: theme.primaryPurple,
          ),
          disabled: false,
          onPressed: () async {
            await handleCopy(currentAddress);
          },
          backgroundColor: Colors.transparent,
          textColor: theme.primaryPurple,
          defaultBorderSide: BorderSide(color: theme.modalBorder),
        ),
        TileButton(
          icon: AppIconView(
            icon: AppIcon.setAmount,
            size: 24,
            color: theme.primaryPurple,
          ),
          disabled: false,
          onPressed: _handleAmountDialog,
          backgroundColor: Colors.transparent,
          textColor: theme.primaryPurple,
          defaultBorderSide: BorderSide(color: theme.modalBorder),
        ),
        if (chain.slip44 == kBitcoinlip44)
          TileButton(
            icon: AppIconView(
              icon: AppIcon.book,
              size: 24,
              color: theme.primaryPurple,
            ),
            disabled: false,
            onPressed: () async {
              await showBtcAddressesModal(
                context: context,
                onAddressSelected: (String address) {
                  if (!mounted) return;
                  setState(() {
                    selectedBtcAddress = address;
                  });
                },
              );
              if (!mounted) return;
              await _loadBtcCurrentAddress();
            },
            backgroundColor: Colors.transparent,
            textColor: theme.primaryPurple,
            defaultBorderSide: BorderSide(color: theme.modalBorder),
          ),
        if (account != null && chain.slip44 == kZilliqaSlip44)
          TileButton(
            icon: AppIconView(
              icon: AppIcon.bitcoinAddress,
              size: 24,
              color: theme.primaryPurple,
            ),
            disabled: legacyAddress == null || account.addrType == 0,
            onPressed: () {
              if (legacyAddress != null) {
                setState(() {
                  useLegacyAddress = !useLegacyAddress;
                });
              }
            },
            backgroundColor: Colors.transparent,
            textColor: theme.primaryPurple,
            defaultBorderSide: BorderSide(color: theme.modalBorder),
          ),
        TileButton(
          icon: AppIconView(
            icon: AppIcon.share,
            size: 24,
            color: theme.primaryPurple,
          ),
          disabled: false,
          onPressed: () async {
            await handleShare(token, currentAddress, theme, chain);
          },
          backgroundColor: Colors.transparent,
          textColor: theme.primaryPurple,
          defaultBorderSide: BorderSide(color: theme.modalBorder),
        ),
      ],
    );
  }

  Future<void> _handleAmountDialog() async {
    _amountController.text = amount;
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return;

    final result = await showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        final theme = Provider.of<AppState>(context).currentTheme;

        return AlertDialog(
          backgroundColor: theme.background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: theme.modalBorder),
          ),
          title: Text(
            l10n.receivePageAmountDialogTitle,
            style: theme.titleMedium.copyWith(
              color: theme.textPrimary,
            ),
          ),
          content: TextField(
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9\,\.]')),
              TextInputFormatter.withFunction((oldValue, newValue) {
                return TextEditingValue(
                  text: newValue.text.replaceAll(',', '.'),
                  selection: newValue.selection,
                );
              }),
              TextInputFormatter.withFunction((oldValue, newValue) {
                if (newValue.text.isEmpty) return newValue;
                if (newValue.text.split('.').length > 2) return oldValue;
                return newValue;
              }),
            ],
            decoration: InputDecoration(
              hintText: l10n.receivePageAmountDialogHint,
              hintStyle: TextStyle(color: theme.textSecondary),
              enabledBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: theme.primaryPurple),
              ),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: theme.primaryPurple, width: 2),
              ),
            ),
            style: theme.bodyLarge.copyWith(
              color: theme.textPrimary,
            ),
            autofocus: true,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                l10n.receivePageAmountDialogCancel,
                style: theme.labelMedium.copyWith(color: theme.textSecondary),
              ),
            ),
            TextButton(
              onPressed: () {
                if (_amountController.text.isEmpty) {
                  _amountController.text = '0';
                }
                Navigator.pop(context, _amountController.text);
              },
              child: Text(
                l10n.receivePageAmountDialogConfirm,
                style: theme.labelMedium.copyWith(
                  color: theme.primaryPurple,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (result != null) {
      setState(() {
        amount = result;
      });
    }
  }
}
