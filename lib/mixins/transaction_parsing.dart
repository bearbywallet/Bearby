import 'dart:convert';
import 'package:bearby/config/web3_constants.dart';
import 'package:bearby/src/rust/models/transactions/btc.dart';
import 'package:bearby/src/rust/models/transactions/history.dart';
import 'package:bearby/src/rust/models/transactions/base_token.dart';
import 'package:bearby/src/rust/models/transactions/monero.dart';
import 'package:bearby/src/rust/models/transactions/solana.dart';
import 'package:bearby/src/rust/models/transactions/tron.dart';

/// Parses JSON numbers that may arrive as [int] or as decimal / 0x-prefixed
/// [String] into a [BigInt]. Returns `null` for absent or unparseable values.
BigInt? _parseBigInt(Object? value) {
  if (value == null) return null;
  if (value is int) return BigInt.from(value);
  if (value is String) return BigInt.tryParse(value);
  return null;
}

class ParsedEvmReceipt {
  final String? transactionHash;
  final String? signedTransaction;
  final BigInt? nonce;
  final String? sender;
  final String? recipient;
  final String? contractAddress;
  final BigInt? gasUsed;
  final BigInt? gasLimit;
  final BigInt? gasPrice;
  final BigInt? effectiveGasPrice;
  final BigInt? blobGasUsed;
  final BigInt? blobGasPrice;
  final BigInt? blockNumber;
  final int? statusCode;
  final String? amount;
  final BigInt? fee;
  final String? sig;
  final String? error;

  ParsedEvmReceipt({
    this.transactionHash,
    this.signedTransaction,
    this.nonce,
    this.sender,
    this.recipient,
    this.contractAddress,
    this.gasUsed,
    this.gasLimit,
    this.gasPrice,
    this.effectiveGasPrice,
    this.blobGasUsed,
    this.blobGasPrice,
    this.blockNumber,
    this.statusCode,
    this.amount,
    this.fee,
    this.sig,
    this.error,
  });

  factory ParsedEvmReceipt.fromJson(Map<String, dynamic> json) {
    return ParsedEvmReceipt(
      transactionHash: json['transactionHash'] as String?,
      signedTransaction: json['signedTransaction'] as String?,
      nonce: _parseBigInt(json['nonce']),
      sender: json['from'] as String?,
      recipient: json['to'] as String?,
      contractAddress: json['contractAddress'] as String?,
      gasUsed: _parseBigInt(json['gasUsed']),
      gasLimit: _parseBigInt(json['gasLimit']),
      gasPrice: _parseBigInt(json['gasPrice']),
      effectiveGasPrice: _parseBigInt(json['effectiveGasPrice']),
      blobGasUsed: _parseBigInt(json['blobGasUsed']),
      blobGasPrice: _parseBigInt(json['blobGasPrice']),
      blockNumber: _parseBigInt(json['blockNumber']),
      statusCode: _parseStatus(json['status']),
      amount: json['value'] as String?,
      fee: _parseBigInt(json['fee']),
      sig: json['signature'] as String?,
      error: json['error'] as String?,
    );
  }

  static int? _parseStatus(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is String) {
      if (value == kHexOne) return 1;
      if (value == kHexZero) return 0;
      return int.tryParse(value);
    }
    return null;
  }
}

class ParsedScillaReceipt {
  final String? transactionHash;
  final BigInt? nonce;
  final String? sender;
  final String? recipient;
  final BigInt? gasLimit;
  final BigInt? gasPrice;
  final BigInt? blockNumber;
  final int? statusCode;
  final String? amount;
  final BigInt? fee;
  final String? sig;
  final String? error;

  ParsedScillaReceipt({
    this.transactionHash,
    this.nonce,
    this.sender,
    this.recipient,
    this.gasLimit,
    this.gasPrice,
    this.blockNumber,
    this.statusCode,
    this.amount,
    this.fee,
    this.sig,
    this.error,
  });

  factory ParsedScillaReceipt.fromJson(Map<String, dynamic> json) {
    return ParsedScillaReceipt(
      transactionHash: json['hash'] as String?,
      nonce: _parseBigInt(json['nonce']),
      sender: json['senderAddr'] as String?,
      recipient: json['toAddr'] as String?,
      gasLimit: _parseBigInt(json['gasLimit']),
      gasPrice: _parseBigInt(json['gasPrice']),
      blockNumber: _parseBigInt(json['blockNumber']),
      statusCode: json['status'] as int?,
      amount: json['amount'] as String?,
      fee: _parseBigInt(json['fee']),
      sig: json['signature'] as String?,
      error: json['error'] as String?,
    );
  }
}

class ParsedSignedMessage {
  final String? type;
  final String? message;
  final String? signature;
  final String? pubKey;
  final String? signer;
  final Map<String, dynamic>? typedData;
  final String? cowOrderUid;
  final String? cowExplorerUrl;

  ParsedSignedMessage({
    this.type,
    this.message,
    this.signature,
    this.pubKey,
    this.signer,
    this.typedData,
    this.cowOrderUid,
    this.cowExplorerUrl,
  });

  factory ParsedSignedMessage.fromJson(Map<String, dynamic> json) {
    return ParsedSignedMessage(
      type: json['type'] as String?,
      message: json['message'] as String?,
      signature: json['signature'] as String?,
      pubKey: json['pubKey'] as String?,
      signer: json['signer'] as String?,
      typedData: json['typedData'] as Map<String, dynamic>?,
      cowOrderUid: json['cowOrderUid'] as String?,
      cowExplorerUrl: json['cowExplorerUrl'] as String?,
    );
  }

  bool get isPersonalSign => type == 'personal_sign';
  bool get isTypedData => type == 'eth_signTypedData_v4';

  String get decodedMessage {
    if (message == null) return '';
    if (message!.startsWith('0x')) {
      try {
        final hex = message!.substring(2);
        final bytes = <int>[];
        for (var i = 0; i < hex.length; i += 2) {
          bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
        }
        return utf8.decode(bytes);
      } catch (_) {
        return message!;
      }
    }
    return message!;
  }

  String? get domainName => typedData?['domain']?['name'] as String?;
  int? get domainChainId => typedData?['domain']?['chainId'] as int?;
  String? get domainContract =>
      typedData?['domain']?['verifyingContract'] as String?;
  String? get primaryType => typedData?['primaryType'] as String?;
  Map<String, dynamic>? get typedMessage =>
      typedData?['message'] as Map<String, dynamic>?;

  String get displayType {
    if (isPersonalSign) return 'Personal Sign';
    if (isTypedData) return 'EIP-712';
    return 'Unknown';
  }
}

extension HistoricalTransactionInfoExt on HistoricalTransactionInfo {
  ParsedEvmReceipt? get evmReceipt {
    if (evm == null) return null;
    try {
      final json = jsonDecode(evm!) as Map<String, dynamic>;
      return ParsedEvmReceipt.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  ParsedScillaReceipt? get scillaReceipt {
    if (scilla == null) return null;
    try {
      final json = jsonDecode(scilla!) as Map<String, dynamic>;
      return ParsedScillaReceipt.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  TransactionBitcoin? get btcReceipt => btc;
  TransactionTron? get tronReceipt => tron;
  TransactionSolana? get solanaReceipt => solana;
  MoneroHistoryInfo? get moneroReceipt => monero;

  ParsedSignedMessage? get parsedSignedMessage {
    if (signedMessage == null) return null;
    try {
      final json = jsonDecode(signedMessage!) as Map<String, dynamic>;
      return ParsedSignedMessage.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  bool get isSignedMessage => signedMessage != null;
  String? get cowExplorerUrl => parsedSignedMessage?.cowExplorerUrl;
  bool get isEvmTransaction => evm != null;
  bool get isScillaTransaction => scilla != null;
  bool get isBtcTransaction => btc != null;
  bool get isTronTransaction => tron != null;
  bool get isSolanaTransaction => solana != null;
  bool get isMoneroTransaction => monero != null;

  String get chainType {
    if (evm != null) return 'EVM';
    if (scilla != null) return 'Scilla';
    if (btc != null) return 'BTC';
    if (tron != null) return 'Tron';
    if (solana != null) return 'Solana';
    if (monero != null) return 'XMR';
    return 'Unknown';
  }

  String get transactionHash {
    return metadata.hash ??
        monero?.txHash ??
        tron?.txId ??
        solana?.txId ??
        evmReceipt?.transactionHash ??
        scillaReceipt?.transactionHash ??
        '';
  }

  /// EIP-2718 signed raw tx (`0x…`) when present — used by WC eth_signTransaction.
  String? get signedEvmTransaction => evmReceipt?.signedTransaction;

  String? get icon => metadata.icon;
  String? get title => metadata.title;
  BaseTokenInfo? get tokenInfo => metadata.tokenInfo;
  BigInt get chainHash => metadata.chainHash;

  String get sender {
    if (monero != null) {
      return monero!.from;
    }
    if (btc != null) {
      return btc?.input.firstOrNull?.previousOutput.txid ?? '';
    }
    if (tron != null) {
      return tron?.ownerAddress ?? '';
    }
    return evmReceipt?.sender ?? scillaReceipt?.sender ?? '';
  }

  String get recipient {
    if (monero != null) {
      return monero!.to;
    }
    if (btc != null || tron != null || solana != null) {
      return '';
    }
    return evmReceipt?.recipient ?? scillaReceipt?.recipient ?? '';
  }

  String? get contractAddress {
    return evmReceipt?.contractAddress;
  }

  BigInt? get nonce {
    return evmReceipt?.nonce ?? scillaReceipt?.nonce;
  }

  BigInt? get gasUsed => evmReceipt?.gasUsed;
  BigInt? get gasLimit => evmReceipt?.gasLimit ?? scillaReceipt?.gasLimit;
  BigInt? get gasPrice => evmReceipt?.gasPrice ?? scillaReceipt?.gasPrice;
  BigInt? get effectiveGasPrice => evmReceipt?.effectiveGasPrice;
  BigInt? get blobGasUsed => evmReceipt?.blobGasUsed;
  BigInt? get blobGasPrice => evmReceipt?.blobGasPrice;
  BigInt? get blockNumber {
    if (monero != null && monero!.blockNumber > BigInt.zero) {
      return monero!.blockNumber;
    }
    return evmReceipt?.blockNumber ?? scillaReceipt?.blockNumber;
  }

  int? get statusCode => evmReceipt?.statusCode ?? scillaReceipt?.statusCode;

  String get amount {
    if (monero != null) {
      return monero!.amount;
    }
    if (btc != null && metadata.tokenInfo?.value == null) {
      final total = btc!.output.fold<BigInt>(
        BigInt.zero,
        (sum, out) => sum + out.value,
      );
      return total.toString();
    }
    return metadata.tokenInfo?.value ??
        evmReceipt?.amount ??
        scillaReceipt?.amount ??
        '0';
  }

  BigInt get fee {
    if (monero != null) {
      return BigInt.tryParse(monero!.fee) ?? BigInt.zero;
    }

    if (btc != null) {
      return btc?.fee ?? BigInt.zero;
    }

    if (solana != null) {
      return solana?.fee ?? BigInt.zero;
    }

    if (evm != null) {
      final receipt = evmReceipt;
      if (receipt?.fee != null) return receipt!.fee!;

      final gasUsed = receipt?.gasUsed;
      final effectivePrice = receipt?.effectiveGasPrice ?? receipt?.gasPrice;

      if (gasUsed != null && effectivePrice != null) {
        return gasUsed * effectivePrice;
      }
    }

    if (scilla != null) {
      final receipt = scillaReceipt;
      if (receipt?.fee != null) return receipt!.fee!;

      final gasLimit = receipt?.gasLimit;
      final gasPrice = receipt?.gasPrice;

      if (gasLimit != null && gasPrice != null) {
        return gasLimit * gasPrice;
      }
    }

    return btc?.fee ?? BigInt.zero;
  }

  String? get sig {
    return evmReceipt?.sig ?? scillaReceipt?.sig;
  }

  String? get error {
    return evmReceipt?.error ?? scillaReceipt?.error;
  }
}
