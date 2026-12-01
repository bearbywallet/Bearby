import 'package:bearby/components/app_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:bearby/components/button.dart';
import 'package:bearby/components/custom_app_bar.dart';
import 'package:bearby/components/option_list.dart';
import 'package:bearby/components/smart_input.dart';
import 'package:bearby/config/pq.dart';
import 'package:bearby/config/storage_keys.dart';
import 'package:bearby/mixins/adaptive_size.dart';
import 'package:bearby/mixins/preprocess_url.dart';
import 'package:bearby/mixins/status_bar.dart';
import 'package:bearby/components/image_cache.dart';
import 'package:bearby/src/rust/api/provider.dart';
import 'package:bearby/src/rust/models/provider.dart';
import 'package:bearby/state/app_state.dart';
import 'package:bearby/utils/networks_loader.dart';
import 'package:bearby/theme/app_theme.dart';
import 'package:bearby/l10n/app_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:bearby/router.dart';

class SetupNetworkSettingsPage extends StatefulWidget {
  const SetupNetworkSettingsPage({super.key});

  @override
  State<SetupNetworkSettingsPage> createState() =>
      _SetupNetworkSettingsPageState();
}

class _SetupNetworkSettingsPageState extends State<SetupNetworkSettingsPage>
    with StatusBarMixin {
  String? _errorMessage;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  NetworkConfigInfo? selectedNetwork;
  bool optionsDisabled = false;
  List<NetworkConfigInfo> networks = [];

  @override
  void initState() {
    super.initState();
    _loadChains();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<NetworkConfigInfo> get filteredNetworks {
    if (_searchQuery.isEmpty) {
      return networks;
    }
    return networks.where((network) {
      final searchLower = _searchQuery.toLowerCase();
      return network.name.toLowerCase().contains(searchLower) ||
          network.chain.toLowerCase().contains(searchLower) ||
          network.chainId.toString().contains(searchLower);
    }).toList();
  }

  Future<void> _loadChains() async {
    try {
      final appState = Provider.of<AppState>(context, listen: false);
      final (mainnetChains, testnetChains) = await loadBundledNetworks();
      final enabledStr =
          await appState.storage.get_(key: StorageKeys.testnetEnabled);
      final testnetEnabled = enabledStr == 'true';

      final storedProviders = await getProviders();
      final bundledChains = testnetEnabled
          ? [...mainnetChains, ...testnetChains]
          : mainnetChains;

      if (!mounted) return;
      setState(() {
        networks = _appendUniqueNetworks(
          storedProviders,
          bundledChains,
          includeTestnet: testnetEnabled,
        );
        selectedNetwork ??= networks.isNotEmpty ? networks.first : null;
      });
    } catch (e) {
      setState(() {
        _errorMessage = '$e';
      });
      debugPrint('Error loading chains: $e');
    }
  }

  List<NetworkConfigInfo> _appendUniqueNetworks(
      List<NetworkConfigInfo> storedProviders,
      List<NetworkConfigInfo> jsonChains,
      {bool includeTestnet = false}) {
    final Set<String> jsonNetworkIds =
        jsonChains.map(_createNetworkIdentifier).toSet();
    final List<NetworkConfigInfo> uniqueStoredNetworks = [];

    for (final provider in storedProviders) {
      if (includeTestnet || !(provider.testnet ?? false)) {
        final identifier = _createNetworkIdentifier(provider);
        if (!jsonNetworkIds.contains(identifier)) {
          uniqueStoredNetworks.add(provider);
        }
      }
    }

    return [...jsonChains, ...uniqueStoredNetworks];
  }

  String _createNetworkIdentifier(NetworkConfigInfo network) {
    return '${network.slip44}|${network.chainId}|${network.name.toLowerCase()}';
  }

  OptionItem _buildNetworkItem(NetworkConfigInfo chain, AppTheme theme) {
    final iconSize = AdaptiveSize.getAdaptiveIconSize(context, 32);
    final spacing = AdaptiveSize.getAdaptiveSize(context, 10);
    final isPq = PostQuantumChains.contains(chain);

    return OptionItem(
      child: Row(
        children: [
          SizedBox(
            width: iconSize,
            height: iconSize,
            child: AsyncImage(
              url: viewChain(network: chain, theme: theme.value),
              fit: BoxFit.contain,
              errorWidget: const Icon(Icons.error),
            ),
          ),
          SizedBox(width: spacing),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  chain.name,
                  style: theme.bodyText1.copyWith(
                    color: theme.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  chain.chain,
                  style: theme.bodySmall.copyWith(
                    color: theme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (isPq)
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 4),
              child: Tooltip(
                message: 'Post-quantum protected',
                child: SvgPicture.asset(
                  'assets/icons/atom.svg',
                  width: 18,
                  height: 18,
                  colorFilter:
                      ColorFilter.mode(theme.primaryPurple, BlendMode.srcIn),
                ),
              ),
            ),
        ],
      ),
      isSelected: selectedNetwork == chain,
      onSelect: () => setState(() => selectedNetwork = chain),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<AppState>(context).currentTheme;
    final adaptivePadding = AdaptiveSize.getAdaptivePadding(context, 16);
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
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
                    title: l10n.networkPageTitle,
                    onBackPressed: () => context.pop(),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: adaptivePadding),
                  child: SmartInput(
                    controller: _searchController,
                    hint: l10n.setupNetworkSettingsPageSearchHint,
                    leftIcon: AppIcon.search,
                    onChanged: (value) => setState(() => _searchQuery = value),
                    borderColor: theme.textPrimary,
                    focusedBorderColor: theme.primaryPurple,
                    height: 48,
                    fontSize: 16,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                ),
                if (_errorMessage != null)
                  Padding(
                    padding: EdgeInsets.all(adaptivePadding),
                    child: Text(
                      _errorMessage!,
                      style: theme.bodyText2.copyWith(
                        color: theme.danger,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  )
                else if (filteredNetworks.isEmpty)
                  Expanded(
                    child: Center(
                      child: Text(
                        networks.isEmpty
                            ? l10n.setupNetworkSettingsPageNoNetworks
                            : l10n.setupNetworkSettingsPageNoResults(
                                _searchQuery),
                        style: theme.bodyLarge.copyWith(
                          color: theme.textSecondary,
                        ),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: adaptivePadding),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 16),
                            OptionsList(
                              disabled: optionsDisabled,
                              options: filteredNetworks
                                  .map((chain) =>
                                      _buildNetworkItem(chain, theme))
                                  .toList(),
                              unselectedOpacity: 0.5,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.all(adaptivePadding),
                  child: CustomButton(
                    textColor: theme.buttonText,
                    backgroundColor: theme.primaryPurple,
                    text: l10n.setupNetworkSettingsPageNextButton,
                    onPressed: (filteredNetworks.isEmpty ||
                            selectedNetwork == null)
                        ? () {}
                        : () {
                            context.push(AppRoutes.newWalletOptions,
                                extra: {'chain': selectedNetwork!});
                          },
                    borderRadius: 30.0,
                    height: 56.0,
                  ),
                )
              ],
            ),
          ),
        ),
      ),
    );
  }
}
