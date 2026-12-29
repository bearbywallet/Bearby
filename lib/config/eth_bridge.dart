import 'package:bearby/config/web3_constants.dart';
import 'package:bearby/src/rust/models/account.dart';
import 'package:bearby/src/rust/models/ftoken.dart';
import 'package:bearby/src/rust/models/provider.dart';

// Only these fixed markets can start the in-wallet browser from Receive.
// No account, amount, address or URL is supplied by the caller.
enum EthBridgeSource {
  base('Base', 'base', 'ETH'),
  arbitrum('Arbitrum', 'arbitrum', 'ETH'),
  optimism('Optimism', 'optimism', 'ETH'),
  baseUsdc('Base', 'base', 'USDC'),
  arbitrumUsdc('Arbitrum', 'arbitrum', 'USDC'),
  optimismUsdc('Optimism', 'optimism', 'USDC');

  const EthBridgeSource(this.label, this.network, this.asset);
  final String label;
  final String network;
  final String asset;

  Uri get market => Uri.https(
        'www.bitpont.com',
        '/bridge/$network/${asset.toLowerCase()}/ethereum/eth/',
      );
}

bool canBridgeToEthereum(
  NetworkConfigInfo chain,
  FTokenInfo token,
  AccountInfo account,
) =>
    chain.slip44 == kEthereumSlip44 &&
    chain.chainId == BigInt.one &&
    chain.testnet != true &&
    account.addrType == kEvmAddressType &&
    RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(account.addr) &&
    account.addr != '0x0000000000000000000000000000000000000000' &&
    token.chainHash == chain.chainHash &&
    token.addrType == kEvmAddressType &&
    token.native &&
    token.decimals == kDefaultEvmDecimals &&
    token.symbol == 'ETH' &&
    token.addr == '0x0000000000000000000000000000000000000000';
