import 'package:bearby/components/app_icon.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:bearby/components/biometric_switch.dart';
import 'package:bearby/components/bip39_discovery_section.dart';
import 'package:bearby/components/custom_app_bar.dart';
import 'package:bearby/components/glass_message.dart';
import 'package:provider/provider.dart';
import 'package:bearby/components/load_button.dart';
import 'package:bearby/components/smart_input.dart';
import 'package:bearby/config/argon.dart';
import 'package:bearby/config/bip_purposes.dart';
import 'package:bearby/config/cipher.dart';
import 'package:bearby/config/web3_constants.dart';
import 'package:bearby/mixins/adaptive_size.dart';
import 'package:bearby/mixins/status_bar.dart';
import 'package:bearby/modals/encryption_settings.dart';
import 'package:bearby/src/rust/api/auth.dart';
import 'package:bearby/src/rust/api/provider.dart';
import 'package:bearby/src/rust/api/wallet.dart';
import 'package:bearby/src/rust/models/ftoken.dart';
import 'package:bearby/src/rust/models/keypair.dart';
import 'package:bearby/src/rust/models/provider.dart';
import 'package:bearby/src/rust/models/settings.dart';
import 'package:bearby/src/rust/models/wallet.dart';
import 'package:bearby/state/app_state.dart' show AppState;
import 'package:bearby/l10n/app_localizations.dart';
import 'package:bearby/utils/networks_loader.dart';
import 'package:bearby/utils/utils.dart';
import 'package:go_router/go_router.dart';
import 'package:bearby/router.dart';

class PasswordSetupPage extends StatefulWidget {
  const PasswordSetupPage({super.key});

  @override
  State<PasswordSetupPage> createState() => _PasswordSetupPageState();
}

class _PasswordSetupPageState extends State<PasswordSetupPage>
    with StatusBarMixin {
  static const int _kTotalScanAccounts = 250;
  static const int _kScanChunkSize = 50;

  List<String>? _bip39List;
  NetworkConfigInfo? _chain;
  KeyPairInfo? _keys;
  int _selectedCipherIndex = CipherDefaults.defaultCipherIndex;
  WalletArgonParamsInfo _argonParams = Argon2DefaultParams.owaspDefault();
  late AppState _appState;

  List<String> _authMethods = [];
  bool _useDeviceAuth = true;
  bool _zilLegacy = false;
  bool _bypassChecksumValidation = false;
  int _derivationType = 0;
  bool _isRestore = false;

  String? _errorMessage;
  bool _disabled = false;
  bool _walletNameInitialized = false;
  bool _updatedArgs = false;

  List<Bip39DiscoveredAccountInfo> _discoveredAccounts = [];
  List<NetworkConfigInfo> _scanChains = [];
  bool _isScanningAccounts = false;
  int _scannedAccountsCount = 0;
  Future<void>? _scanFuture;

  final _btnController = RoundedLoadingButtonController();

  final _walletNameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _restoreHeightController = TextEditingController();
  final _passwordInputKey = GlobalKey<SmartInputState>();
  final _confirmPasswordInputKey = GlobalKey<SmartInputState>();

  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    if (_updatedArgs) return;

    final args = GoRouterState.of(context).extra as Map<String, dynamic>?;
    final bip39 = args?['bip39'] as List<String>?;
    final chain = args?['chain'] as NetworkConfigInfo?;
    final keys = args?['keys'] as KeyPairInfo?;
    final bypassChecksumValidation = args?['ignore_checksum'] as bool?;
    final derivationType = (args?['derivation_type'] as int?) ?? 0;
    final isRestore = (args?['is_restore'] as bool?) ?? false;

    if (bip39 == null && chain == null && keys == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.go(AppRoutes.initial);
      });
    } else {
      setState(() {
        _bip39List = bip39;
        _chain = chain;
        _keys = keys;
        _bypassChecksumValidation = bypassChecksumValidation ?? false;
        _derivationType = derivationType;
        _isRestore = isRestore;

        if (_chain?.slip44 == kZilliqaSlip44) {
          _zilLegacy = true;
        }

        _updatedArgs = true;
      });

      if (bip39 != null && chain != null) {
        if (derivationType != 0) {
          _scanFuture = _startMoneroAccountDerivation(
            mnemonicWords: List<String>.from(bip39),
            derivationType: derivationType,
            chain: chain,
          );
        } else {
          _scanFuture = _startAccountDiscovery(
            mnemonicWords: List<String>.from(bip39),
            chain: chain,
            mnemonicCheck: !(bypassChecksumValidation ?? false),
          );
        }
      }
    }

    if (!_walletNameInitialized) {
      _walletNameController.text = _generateWalletName();
      _walletNameInitialized = true;
    }
  }

  @override
  void initState() {
    super.initState();

    _appState = Provider.of<AppState>(context, listen: false);
    _walletNameController.text = '';

    _checkAuthMethods();
  }

  @override
  void dispose() {
    _bip39List?.zeroize();
    if (_keys != null) {
      _keys = _keys!.zeroize();
    }
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _walletNameController.dispose();
    _restoreHeightController.dispose();
    _btnController.dispose();
    super.dispose();
  }

  String _generateWalletName() {
    String type;
    if (_bip39List != null) {
      type = AppLocalizations.of(context)!.passwordSetupPageSeedType;
    } else if (_keys != null) {
      type = AppLocalizations.of(context)!.passwordSetupPageKeyType;
    } else {
      type = "";
    }

    String networkName = _chain?.name ??
        AppLocalizations.of(context)!.passwordSetupPageUniversalNetwork;
    int walletNumber = _appState.wallets.length + 1;
    return "$networkName #$walletNumber ($type)";
  }

  bool get _isFormValid {
    final name = _walletNameController.text.trim();
    final pwd = _passwordController.text;
    final confirm = _confirmPasswordController.text;
    return name.isNotEmpty &&
        name.length <= 32 &&
        pwd.length >= 6 &&
        pwd == confirm;
  }

  void _handleInputSubmit(String _) {
    if (_disabled) return;
    if (_isFormValid) {
      _createWallet();
    } else {
      _validatePasswords();
    }
  }

  bool _validatePasswords() {
    if (_walletNameController.text.trim().isEmpty) {
      setState(() {
        _errorMessage =
            AppLocalizations.of(context)!.passwordSetupPageEmptyWalletNameError;
        _disabled = false;
      });
      return false;
    }

    if (_walletNameController.text.length > 32) {
      setState(() {
        _errorMessage =
            AppLocalizations.of(context)!.passwordSetupPageLongWalletNameError;
        _disabled = false;
      });
      return false;
    }

    if (_passwordController.text.length < 6) {
      _passwordInputKey.currentState?.shake();
      setState(() {
        _errorMessage =
            AppLocalizations.of(context)!.passwordSetupPageShortPasswordError;
        _disabled = false;
      });
      return false;
    }

    if (_passwordController.text != _confirmPasswordController.text) {
      _confirmPasswordInputKey.currentState?.shake();
      setState(() {
        _disabled = false;
        _errorMessage = AppLocalizations.of(context)!
            .passwordSetupPageMismatchPasswordError;
      });
      return false;
    }
    return true;
  }

  Future<List<NetworkConfigInfo>> _resolveSupportedScanChains(
    NetworkConfigInfo primaryChain,
  ) async {
    final Map<BigInt, NetworkConfigInfo> byHash = {
      primaryChain.chainHash: primaryChain,
    };

    try {
      final stored = await getProviders();
      for (final p in stored) {
        if ((p.testnet ?? false) == (primaryChain.testnet ?? false)) {
          byHash.putIfAbsent(p.chainHash, () => p);
        }
      }
    } catch (e) {
      debugPrint("Error loading stored providers for scan: $e");
    }

    if (primaryChain.testnet != true) {
      try {
        final (mainnetChains, _) = await loadBundledNetworks();
        for (final net in mainnetChains) {
          byHash.putIfAbsent(net.chainHash, () => net);
        }
      } catch (e) {
        debugPrint("Error loading bundled networks for scan: $e");
      }
    }

    return byHash.values.toList();
  }

  Future<void> _startMoneroAccountDerivation({
    required List<String> mnemonicWords,
    required int derivationType,
    required NetworkConfigInfo chain,
  }) async {
    final mnemonicStr = mnemonicWords.join(' ').trim();
    if (mnemonicStr.isEmpty) return;

    try {
      final firstAccount = await deriveMoneroFirstAccount(
        mnemonicStr: mnemonicStr,
        derivationType: derivationType,
        primaryChain: chain,
      );
      if (mounted) {
        setState(() {
          _discoveredAccounts = [firstAccount];
          _scanChains = [chain];
          _isScanningAccounts = false;
          _scannedAccountsCount = 1;
        });
      }
    } catch (e) {
      debugPrint("Error deriving Monero account: $e");
      if (mounted) {
        setState(() => _isScanningAccounts = false);
      }
    }
  }

  Future<void> _startAccountDiscovery({
    required List<String> mnemonicWords,
    required NetworkConfigInfo chain,
    required bool mnemonicCheck,
  }) async {
    final mnemonicStr = mnemonicWords.join(' ');
    if (mnemonicStr.trim().isEmpty) return;

    if (mounted) {
      setState(() {
        _isScanningAccounts = true;
        _scannedAccountsCount = 0;
      });
    }

    try {
      final firstAccount = await deriveBip39FirstAccount(
        mnemonicStr: mnemonicStr,
        passphrase: "",
        mnemonicCheck: mnemonicCheck,
        primaryChain: chain,
        chains: [chain],
      );
      if (mounted) {
        setState(() {
          _discoveredAccounts = [firstAccount];
        });
      }
    } catch (e) {
      debugPrint("Error deriving first BIP39 account: $e");
    }

    final scanChains = await _resolveSupportedScanChains(chain);
    _scanChains = scanChains;

    try {
      final cachedFirst = await deriveBip39FirstAccount(
        mnemonicStr: mnemonicStr,
        passphrase: "",
        mnemonicCheck: mnemonicCheck,
        primaryChain: chain,
        chains: scanChains,
      );
      if (mounted) {
        setState(() {
          _discoveredAccounts = [cachedFirst];
        });
      }
    } catch (_) {}

    final Map<int, Bip39DiscoveredAccountInfo> byIndex = {
      for (final acc in _discoveredAccounts) acc.index: acc,
    };

    int completedScanned = 0;
    final List<Future<void>> chunkFutures = [];

    for (int start = 0;
        start < _kTotalScanAccounts;
        start += _kScanChunkSize) {
      final chunkStart = start;
      chunkFutures.add(() async {
        try {
          final chunkRes = await scanBip39AccountsChunk(
            mnemonicStr: mnemonicStr,
            passphrase: "",
            mnemonicCheck: mnemonicCheck,
            primaryChain: chain,
            chains: scanChains,
            startIndex: chunkStart,
            count: _kScanChunkSize,
            totalTarget: _kTotalScanAccounts,
          );

          for (final acc in chunkRes.accounts) {
            if (acc.index == 0 || acc.hasActivity) {
              byIndex[acc.index] = acc;
            }
          }

          completedScanned = (completedScanned +
                  (chunkRes.scannedTo - chunkRes.scannedFrom))
              .clamp(0, _kTotalScanAccounts);

          final sorted = byIndex.values.toList()
            ..sort((a, b) => a.index.compareTo(b.index));

          if (!mounted) return;
          setState(() {
            _discoveredAccounts = sorted;
            _scannedAccountsCount = completedScanned;
          });
        } catch (e) {
          debugPrint("Error scanning BIP39 chunk at $chunkStart: $e");
        }
      }());
    }

    await Future.wait(chunkFutures);

    if (mounted) {
      setState(() {
        _isScanningAccounts = false;
      });
    }
  }

  void _createWallet() async {
    setState(() {
      _errorMessage = null;
      _disabled = true;
    });

    if (!_validatePasswords()) {
      _btnController.reset();
      return;
    }

    try {
      FocusScope.of(context).unfocus();
      final l10n = AppLocalizations.of(context)!;
      _btnController.start();

      if (_scanFuture != null) {
        await _scanFuture;
      }
      if (!mounted) return;

      final BigInt? chainHash;
      List<NetworkConfigInfo> chains = await getProviders();
      final existingHashes = chains.map((c) => c.chainHash).toSet();
      final matches = chains
          .where((chain) => chain.chainHash == _chain!.chainHash)
          .toList();

      if (matches.isEmpty) {
        chainHash = await addProvider(providerConfig: _chain!);
        existingHashes.add(chainHash);
      } else {
        chainHash = matches.first.chainHash;
      }

      final activeChainHashes = <BigInt>{};
      for (final acc in _discoveredAccounts) {
        for (final cb in acc.chainBalances) {
          activeChainHashes.add(cb.chainHash);
        }
      }
      for (final net in _scanChains) {
        if (activeChainHashes.contains(net.chainHash) &&
            !existingHashes.contains(net.chainHash)) {
          try {
            await addProvider(providerConfig: net);
            existingHashes.add(net.chainHash);
          } catch (_) {}
        }
      }

      String biometricType = "none";
      if (_useDeviceAuth && _authMethods.isNotEmpty) {
        biometricType = _authMethods[0];
      }

      WalletSettingsInfo settings = WalletSettingsInfo(
        cipherOrders: CipherDefaults.getCipherOrders(_selectedCipherIndex),
        argonParams: _argonParams,
        currencyConvert: detectDeviceCurrency(),
        ipfsNode: "dweb.link",
        ensEnabled: true,
        tokensListFetcher: true,
        nodeRankingEnabled: true,
        maxConnections: 5,
        requestTimeoutSecs: 30,
        ratesApiOptions: 1,
      );

      List<FTokenInfo> ftokens = [];

      final int bipPurpose =
          _chain?.slip44 == kBitcoinlip44 ? kBip86Purpose : kBip44Purpose;

      if (_bip39List != null) {
        final accountsToRestore = _discoveredAccounts.isNotEmpty
            ? _discoveredAccounts
                .map((acc) => (
                      BigInt.from(acc.index),
                      l10n.addAccountPageDefaultName(acc.index),
                    ))
                .toList()
            : [(BigInt.zero, l10n.addAccountPageDefaultName(0))];

        final rawHeight = _restoreHeightController.text.trim();
        final BigInt? restoreHeight =
            rawHeight.isNotEmpty ? BigInt.tryParse(rawHeight) : null;

        Bip39AddWalletParams params = Bip39AddWalletParams(
          password: _passwordController.text,
          mnemonicStr: _bip39List!.join(' '),
          accounts: accountsToRestore,
          passphrase: "",
          walletName: _walletNameController.text,
          biometricType: biometricType,
          chainHash: chainHash,
          mnemonicCheck: !_bypassChecksumValidation,
          derivationType: _derivationType,
          restoreHeight: restoreHeight,
          isRestore: _isRestore,
        );

        await addBip39Wallet(
          params: params,
          walletSettings: settings,
          additionalFtokens: ftokens,
        );
      } else if (_keys != null) {
        AddSKWalletParams params = AddSKWalletParams(
          sk: _keys!.sk,
          password: _passwordController.text,
          walletName: _walletNameController.text,
          biometricType: biometricType,
          chainHash: chainHash,
          bipPurpose: bipPurpose,
        );

        await addSkWallet(
          params: params,
          walletSettings: settings,
          ftokens: ftokens,
        );
      } else {
        throw "";
      }

      await _appState.syncData();
      _appState.setSelectedWallet(_appState.wallets.length - 1);
      await _appState.syncData();

      if (_zilLegacy && _chain?.slip44 == kZilliqaSlip44) {
        final totalAccs = _appState.wallet?.accounts.length ?? 0;
        for (int i = 0; i < totalAccs; i++) {
          await zilliqaSwapChain(
            walletIndex: _appState.selectedWalletIndex,
            accountIndex: BigInt.from(i),
          );
        }
        await _appState.syncData();
      }

      await _appState.startTrackHistoryWorker();

      _appState.setSelectedWallet(_appState.wallets.length - 1);
      _bip39List?.zeroize();
      if (_keys != null) {
        _keys = _keys!.zeroize();
      }

      if (!mounted) return;
      _btnController.success();
      context.go(AppRoutes.home);
    } catch (e) {
      debugPrint(e.toString());
      if (!mounted) return;
      setState(() {
        _disabled = false;
        _errorMessage = e.toString();
      });
      _btnController.error();
      Timer(const Duration(seconds: 1), () {
        if (mounted) {
          _btnController.reset();
        }
      });
    }
  }

  void _showEncryptionModal() {
    showEncryptionSettingsModal(
      context: context,
      selectedCipherIndex: _selectedCipherIndex,
      argonParams: _argonParams,
      onSettingsChanged: (
        cipherIndex,
        argonParams,
      ) {
        setState(() {
          _selectedCipherIndex = cipherIndex;
          _argonParams = argonParams;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<AppState>(context).currentTheme;
    final adaptivePadding = AdaptiveSize.getAdaptivePadding(context, 16);
    const inputHeight = 50.0;

    return Scaffold(
      resizeToAvoidBottomInset: true,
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
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: adaptivePadding),
              child: Column(
                children: [
                  CustomAppBar(
                    onBackPressed: () => context.pop(),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: GestureDetector(
                              onTap: _disabled ? null : _showEncryptionModal,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  AppLocalizations.of(context)!
                                      .cipherSettingsPageAdvancedButton,
                                  style: theme.bodyLarge.copyWith(
                                    color: _disabled
                                        ? theme.textSecondary
                                        : theme.primaryPurple,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SmartInput(
                            controller: _walletNameController,
                            hint: AppLocalizations.of(context)!
                                .passwordSetupPageWalletNameHint,
                            fontSize: 18,
                            height: inputHeight,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            focusedBorderColor: theme.primaryPurple,
                            disabled: _disabled,
                            onChanged: (value) {
                              setState(() {
                                _errorMessage = null;
                              });
                            },
                          ),
                          SizedBox(height: adaptivePadding),
                          SmartInput(
                            key: _passwordInputKey,
                            controller: _passwordController,
                            hint: AppLocalizations.of(context)!
                                .passwordSetupPagePasswordHint,
                            fontSize: 18,
                            height: inputHeight,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            focusedBorderColor: theme.primaryPurple,
                            disabled: _disabled,
                            obscureText: _obscurePassword,
                            rightIcon: AppIconState.passwordVisibility(obscured: _obscurePassword),
                            onSubmitted: _handleInputSubmit,
                            onChanged: (value) {
                              setState(() {
                                _errorMessage = null;
                              });
                            },
                            onRightIconTap: () {
                              setState(() {
                                _obscurePassword = !_obscurePassword;
                              });
                            },
                          ),
                          SizedBox(height: adaptivePadding),
                          SmartInput(
                            key: _confirmPasswordInputKey,
                            controller: _confirmPasswordController,
                            hint: AppLocalizations.of(context)!
                                .passwordSetupPageConfirmPasswordHint,
                            height: inputHeight,
                            fontSize: 18,
                            disabled: _disabled,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            obscureText: _obscureConfirmPassword,
                            rightIcon: AppIconState.passwordVisibility(obscured: _obscureConfirmPassword),
                            onSubmitted: _handleInputSubmit,
                            onRightIconTap: () {
                              setState(() {
                                _obscureConfirmPassword =
                                    !_obscureConfirmPassword;
                              });
                            },
                            onChanged: (value) {
                              setState(() {
                                _errorMessage = null;
                              });
                            },
                          ),
                          if (_isRestore &&
                              _chain?.slip44 == kMoneroSlip44 &&
                              _derivationType != 1) ...[
                            SizedBox(height: adaptivePadding),
                            SmartInput(
                              controller: _restoreHeightController,
                              hint: AppLocalizations.of(context)!
                                  .moneroRestoreHeightHint,
                              keyboardType: TextInputType.number,
                              height: inputHeight,
                              fontSize: 16,
                              disabled: _disabled,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              focusedBorderColor: theme.primaryPurple,
                            ),
                          ],
                          const SizedBox(height: 8),
                          if (_errorMessage != null)
                            GlassMessage(
                              message: _errorMessage!,
                              type: GlassMessageType.error,
                            ),
                          if (_chain?.slip44 == kZilliqaSlip44)
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      SvgPicture.asset(
                                        "assets/icons/scilla.svg",
                                        width: 24,
                                        height: 24,
                                        colorFilter: ColorFilter.mode(
                                          theme.textPrimary,
                                          BlendMode.srcIn,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        AppLocalizations.of(context)!
                                            .passwordSetupPageLegacyLabel,
                                        style: theme.bodyLarge.copyWith(
                                          color: theme.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Switch(
                                    value: _zilLegacy,
                                    onChanged: _disabled
                                        ? null
                                        : (value) {
                                            setState(() {
                                              _zilLegacy = value;
                                            });
                                          },
                                    activeThumbColor: theme.primaryPurple,
                                    activeTrackColor: theme.primaryPurple
                                        .withValues(alpha: 0.4),
                                  ),
                                ],
                              ),
                            ),
                          if (_authMethods.isNotEmpty)
                            BiometricSwitch(
                              biometricType: _authMethods.first,
                              value: _useDeviceAuth,
                              disabled: _disabled,
                              onChanged: (value) async {
                                setState(() => _useDeviceAuth = value);
                              },
                            ),
                          if (_bip39List != null)
                            Bip39DiscoverySection(
                              accounts: _discoveredAccounts,
                              primaryChain: _chain,
                              scanChains: _scanChains,
                              isScanning: _isScanningAccounts,
                              scannedCount: _scannedAccountsCount,
                              totalTarget: _kTotalScanAccounts,
                            ),
                          const SizedBox(height: 32),
                        ],
                      ),
                    ),
                  ),
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.only(bottom: adaptivePadding),
                    child: RoundedLoadingButton(
                      color: _isFormValid
                          ? theme.primaryPurple
                          : theme.primaryPurple.withValues(alpha: 0.35),
                      valueColor: theme.buttonText,
                      controller: _btnController,
                      onPressed:
                          (_isFormValid && !_disabled) ? _createWallet : null,
                      child: Text(
                        AppLocalizations.of(context)!
                            .passwordSetupPageCreateButton,
                        style: theme.titleSmall.copyWith(
                          color: _isFormValid
                              ? theme.buttonText
                              : theme.buttonText.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _checkAuthMethods() async {
    try {
      final methods = await getBiometricType();
      if (!mounted) return;
      setState(() {
        _authMethods = methods;
        if (_authMethods.isEmpty || _authMethods.first == "none") {
          _useDeviceAuth = false;
        }
      });
    } catch (e) {
      debugPrint("Error checking auth methods: $e");
      if (!mounted) return;
      setState(() {
        _authMethods = [];
        _useDeviceAuth = false;
      });
    }
  }
}
