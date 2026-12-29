import 'package:bearby/components/async_qrcode.dart';
import 'package:bearby/components/chunked_address_text.dart';
import 'package:bearby/config/eth_bridge.dart';
import 'package:bearby/l10n/app_localizations.dart';
import 'package:bearby/modals/eth_bridge.dart';
import 'package:bearby/pages/browser_page.dart';
import 'package:bearby/pages/receive.dart';
import 'package:bearby/src/rust/models/account.dart';
import 'package:bearby/src/rust/models/ftoken.dart';
import 'package:bearby/src/rust/models/provider.dart';
import 'package:bearby/src/rust/models/wallet.dart';
import 'package:bearby/state/app_state.dart';
import 'package:bearby/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Chain extends Fake implements NetworkConfigInfo {
  @override
  String name = 'Ethereum';
  @override
  String shortName = 'ethereum';
  @override
  BigInt chainId = BigInt.one;
  @override
  BigInt chainHash = BigInt.from(42);
  @override
  int slip44 = 60;
  @override
  bool testnet = false;
}

class _Token extends Fake implements FTokenInfo {
  @override
  BigInt chainHash = BigInt.from(42);
  @override
  String? logo;
  @override
  String name = 'Ethereum';
  @override
  bool native = true;
  @override
  int decimals = 18;
  @override
  int addrType = 1;
  @override
  String symbol = 'ETH';
  @override
  String addr = '0x0000000000000000000000000000000000000000';
}

class _Wallet extends Fake implements WalletInfo {
  @override
  final tokens = <FTokenInfo>[_Token()];
}

class _State extends ChangeNotifier implements AppState {
  @override
  final _Chain chain = _Chain();
  @override
  final currentTheme = DarkTheme();
  @override
  final wallet = _Wallet();
  @override
  AccountInfo account = AccountInfo(
    addr: '0x1111111111111111111111111111111111111111',
    addrType: 1,
    name: 'Demo',
    index: BigInt.zero,
  );

  void switchAccount(AccountInfo next) {
    account = next;
    notifyListeners();
  }

  @override
  Future<void> syncConnections() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> showReceive(WidgetTester tester, _State state) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: Locale('en'),
        home: ReceivePage(),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Receive passes the confirmed market to the wallet browser',
      (tester) async {
    final state = _State();
    await showReceive(tester, state);
    expect(find.byType(BrowserPage), findsNothing);
    final action = find.text('Bridge ETH to Ethereum');
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('From Base'));
    await tester.pumpAndSettle();
    expect(find.byType(BrowserPage), findsNothing);
    await tester.tap(find.text('Open www.bitpont.com'));
    await tester.pump();
    await tester.pump();
    expect(tester.widget<BrowserPage>(find.byType(BrowserPage)).bridge,
        EthBridgeSource.base);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('normal Receive stays available for other networks',
      (tester) async {
    final state = _State();
    state.chain.chainId = BigInt.from(8453);
    await showReceive(tester, state);
    expect(find.text('Receive'), findsOneWidget);
    expect(find.text('Bridge ETH to Ethereum'), findsNothing);
    expect(find.byType(BrowserPage), findsNothing);
  });

  testWidgets('a changed destination cancels the handoff', (tester) async {
    final state = _State();
    await showReceive(tester, state);
    final action = find.text('Bridge ETH to Ethereum');
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('From Base'));
    await tester.pumpAndSettle();
    state.switchAccount(AccountInfo(
      addr: '0x2222222222222222222222222222222222222222',
      addrType: 1,
      name: 'Other',
      index: BigInt.one,
    ));
    await tester.pump();
    await tester.tap(find.text('Open www.bitpont.com'));
    await tester.pumpAndSettle();
    expect(find.byType(BrowserPage), findsNothing);
    expect(find.byType(ReceivePage), findsOneWidget);
    final address =
        tester.widget<ChunkedAddressText>(find.byType(ChunkedAddressText));
    final qr = tester.widget<AsyncQRcode>(find.byType(AsyncQRcode));
    expect(address.address, state.account.addr);
    expect(qr.data, contains(state.account.addr));
  });

  final account = AccountInfo(
    addr: '0x1111111111111111111111111111111111111111',
    addrType: 1,
    name: 'Test',
    index: BigInt.zero,
  );

  test('only native Ethereum mainnet ETH can be the destination', () {
    bool eligible(_Chain c, _Token t) => canBridgeToEthereum(c, t, account);
    expect(eligible(_Chain(), _Token()), isTrue);
    expect(eligible(_Chain()..chainId = BigInt.from(8453), _Token()), isFalse);
    expect(eligible(_Chain()..slip44 = 313, _Token()), isFalse);
    expect(eligible(_Chain()..testnet = true, _Token()), isFalse);
    expect(eligible(_Chain(), _Token()..chainHash = BigInt.zero), isFalse);
    expect(eligible(_Chain(), _Token()..native = false), isFalse);
    expect(eligible(_Chain(), _Token()..symbol = 'WETH'), isFalse);
    expect(eligible(_Chain(), _Token()..addr = account.addr), isFalse);
    expect(eligible(_Chain(), _Token()..decimals = 6), isFalse);
  });

  test('only fixed HTTPS markets, with no wallet or amount parameters', () {
    expect(EthBridgeSource.values.map((source) => source.market.toString()), [
      'https://www.bitpont.com/bridge/base/eth/ethereum/eth/',
      'https://www.bitpont.com/bridge/arbitrum/eth/ethereum/eth/',
      'https://www.bitpont.com/bridge/optimism/eth/ethereum/eth/',
    ]);
  });

  Future<void> present(
      WidgetTester tester, ValueChanged<EthBridgeSource?> done) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
          body: Builder(
              builder: (context) => TextButton(
                    onPressed: () async =>
                        done(await showEthBridgeDialog(context, DarkTheme())),
                    child: const Text('Receive'),
                  ))),
    ));
    await tester.tap(find.text('Receive'));
    await tester.pumpAndSettle();
  }

  for (final source in EthBridgeSource.values) {
    testWidgets('opening ${source.label} needs an explicit confirmation',
        (tester) async {
      final result = <EthBridgeSource?>[];
      await present(tester, result.add);
      expect(find.textContaining('0.40%'), findsOneWidget);
      final open = find.widgetWithText(FilledButton, 'Open www.bitpont.com');
      expect(tester.widget<FilledButton>(open).onPressed, isNull);
      await tester.tap(find.text('From ${source.label}'));
      await tester.pumpAndSettle();
      expect(result, isEmpty);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(result, [source]);
    });
  }

  testWidgets('cancelling after selection returns no market', (tester) async {
    final result = <EthBridgeSource?>[];
    await present(tester, result.add);
    await tester.tap(find.text('From Arbitrum'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, [null]);
  });
}
