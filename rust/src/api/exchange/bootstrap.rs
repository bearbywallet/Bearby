use std::cmp::Ordering;
use std::collections::HashMap;

use flutter_rust_bridge::frb;
use zilpay::background::bg_provider::ProvidersManagement;
use zilpay::background::bg_wallet::WalletManagement;
use zilpay::crypto::slip44::{BITCOIN, TRON, ZILLIQA};
use zilpay::rpc::network_config::ChainConfig;
use zilpay::wallet::bitcoin_wallet::BitcoinWallet;
use zilpay::wallet::wallet_storage::StorageOperations;

use crate::models::exchange::{
    CowMeta, ExchangeAsset, ExchangeProvider, PancakeMeta, ProviderQuote, RelayMeta, SunSwapMeta,
    UniswapMeta,
};
use crate::utils::{
    errors::{BackgroundError, ServiceError},
    helpers::handle,
};

fn chain_matches_network(chain: &ChainConfig, is_testnet: bool) -> bool {
    chain.testnet.unwrap_or(false) == is_testnet
}

fn provider_names(providers: &[ExchangeProvider]) -> String {
    let mut names: Vec<&str> = providers
        .iter()
        .map(|provider| match provider {
            ExchangeProvider::Relay(_) => "Relay",
            ExchangeProvider::Uniswap(_) => "Uniswap",
            ExchangeProvider::PancakeSwap(_) => "PancakeSwap",
            ExchangeProvider::SunSwap(_) => "SunSwap",
            ExchangeProvider::CowSwap(_) => "CowSwap",
        })
        .collect();
    names.sort_unstable();
    names.join(",")
}

/// Deterministic asset order: active chain first, then chains in configured order; within a
/// chain the native coin first, then alphabetically by symbol (address breaks ties).
fn compare_assets(
    a: &ExchangeAsset,
    b: &ExchangeAsset,
    active_chain_hash: u64,
    chain_rank: &HashMap<u64, usize>,
) -> Ordering {
    let key = |asset: &ExchangeAsset| {
        let token = &asset.token;
        (
            token.chain_hash != active_chain_hash,
            chain_rank.get(&token.chain_hash).copied().unwrap_or(usize::MAX),
            !token.native,
        )
    };
    key(a)
        .cmp(&key(b))
        .then_with(|| a.token.symbol.to_lowercase().cmp(&b.token.symbol.to_lowercase()))
        .then_with(|| a.token.addr.cmp(&b.token.addr))
}

#[frb(sync)]
pub fn bootstrap_exchange_providers(
    wallet_index: usize,
    account_index: usize,
) -> Result<Vec<ExchangeAsset>, String> {
    let core = handle()?;
    let all_providers = core.get_providers();
    let wallet = core
        .get_wallet_by_index(wallet_index)
        .map_err(ServiceError::BackgroundError)?;
    let wallet_data = wallet
        .get_wallet_data()
        .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
    let current_is_testnet = all_providers
        .iter()
        .find(|p| p.config.hash() == wallet_data.chain_hash)
        .map(|p| p.config.testnet.unwrap_or(false))
        .ok_or(ServiceError::BackgroundError(
            BackgroundError::ProviderNotExists(wallet_data.chain_hash),
        ))?;

    let mut relay_accounts: HashMap<u32, String> =
        HashMap::with_capacity(wallet_data.slip44_accounts.len());
    for (slip44, bip_accounts) in &wallet_data.slip44_accounts {
        let accounts = bip_accounts
            .get(&wallet_data.bip)
            .or_else(|| bip_accounts.values().next());
        if let Some(account) = accounts.and_then(|items| items.get(account_index)) {
            if *slip44 == BITCOIN {
                let btc_chain_hash = all_providers
                    .iter()
                    .find(|p| {
                        p.config.slip_44 == BITCOIN
                            && chain_matches_network(&p.config, current_is_testnet)
                    })
                    .map(|p| p.config.hash());
                let btc_addr = match btc_chain_hash {
                    Some(hash) => match wallet.get_btc_addresses(account_index, hash) {
                        Ok(chains) => {
                            match zilpay::wallet::bitcoin_wallet::pick_entry_with_most_utxo(&chains)
                                .or_else(|_| {
                                    zilpay::wallet::bitcoin_wallet::pick_primary_btc_entry(&chains)
                                }) {
                                Ok(entry) => {
                                    let _utxo_total: u64 =
                                        entry.utxos.iter().map(|u| u.value).sum();
                                    entry.address.auto_format()
                                }
                                Err(e) => {
                                    eprintln!(
                                        "[btc-relay] pick_entry failed, falling back to account.addr: {e}"
                                    );
                                    account.addr.auto_format()
                                }
                            }
                        }
                        Err(e) => {
                            eprintln!(
                                "[btc-relay] get_btc_addresses failed, falling back to account.addr: {e}"
                            );
                            account.addr.auto_format()
                        }
                    },
                    None => {
                        eprintln!(
                            "[btc-relay] no BTC provider found, falling back to account.addr"
                        );
                        account.addr.auto_format()
                    }
                };
                relay_accounts.insert(*slip44, btc_addr);
            } else {
                relay_accounts.insert(*slip44, account.addr.auto_format());
            }
        }
    }

    eprintln!(
        "[exchange-bootstrap] wallet_index={wallet_index} account_index={account_index} active_chain_hash={} current_is_testnet={current_is_testnet} relay_accounts={}",
        wallet_data.chain_hash,
        relay_accounts.len()
    );

    let total_tokens: usize = all_providers
        .iter()
        .filter(|p| chain_matches_network(&p.config, current_is_testnet))
        .map(|p| p.config.ftokens.len())
        .sum();

    // Position of each chain in the configured provider list; drives the stable cross-chain order.
    let chain_rank: HashMap<u64, usize> = all_providers
        .iter()
        .filter(|p| chain_matches_network(&p.config, current_is_testnet))
        .enumerate()
        .map(|(rank, p)| (p.config.hash(), rank))
        .collect();

    let chain_meta: HashMap<u64, (u32, u64)> = all_providers
        .iter()
        .filter(|p| chain_matches_network(&p.config, current_is_testnet))
        .map(|p| (p.config.hash(), (p.config.slip_44, p.config.chain_id())))
        .collect();

    let make_providers = |addr_prefix: u8,
                          slip_44: u32,
                          chain_id: u64,
                          chain_hash: u64|
     -> Vec<ExchangeProvider> {
        let account_addr = relay_accounts.get(&slip_44);
        let mut providers = Vec::with_capacity(5);

        if let Some(account_addr) = account_addr {
            if addr_prefix == 1
                && slip_44 != ZILLIQA
                && crate::models::exchange::uniswap::is_supported_chain(chain_id)
            {
                if let Some(meta) =
                    UniswapMeta::for_chain(chain_hash, chain_id, slip_44, account_addr)
                {
                    providers.push(ExchangeProvider::Uniswap(meta));
                }
            }

            if addr_prefix == 1
                && slip_44 != ZILLIQA
                && crate::models::exchange::pancakeswap::is_supported_chain(chain_id)
            {
                if let Some(meta) =
                    PancakeMeta::for_chain(chain_hash, chain_id, slip_44, account_addr)
                {
                    providers.push(ExchangeProvider::PancakeSwap(meta));
                }
            }

            if let Some(meta) = RelayMeta::for_chain(
                chain_hash,
                addr_prefix,
                chain_id,
                account_addr,
            ) {
                providers.push(ExchangeProvider::Relay(meta));
            }

            if addr_prefix == 4 && slip_44 == TRON {
                if let Some(meta) = SunSwapMeta::for_chain(chain_hash, chain_id, slip_44, account_addr)
                {
                    providers.push(ExchangeProvider::SunSwap(meta));
                }
            }

            if addr_prefix == 1
                && slip_44 != ZILLIQA
                && crate::models::exchange::cowswap::is_supported_chain(chain_id)
            {
                if let Some(meta) =
                    CowMeta::for_chain(chain_hash, chain_id, slip_44, account_addr)
                {
                    providers.push(ExchangeProvider::CowSwap(meta));
                }
            }
        }

        providers
    };

    let resolve_halted =
        |_providers: &[ExchangeProvider], _slip_44: u32, _chain_id: u64| false;

    let active_chain_hash = wallet_data.chain_hash;
    let scope_providers = |providers: &mut Vec<ExchangeProvider>, token_chain_hash: u64| {
        if token_chain_hash != active_chain_hash {
            providers.retain(ExchangeProvider::is_bridge);
        }
    };

    let mut assets: HashMap<(u64, usize, u8), ExchangeAsset> = HashMap::with_capacity(total_tokens);

    for provider in all_providers
        .into_iter()
        .filter(|p| chain_matches_network(&p.config, current_is_testnet))
    {
        let chain = provider.config;
        let slip_44 = chain.slip_44;
        let chain_id = chain.chain_id();
        for token in chain.ftokens {
            let addr_prefix = token.addr.prefix_type();
            let key = (token.chain_hash, token.addr.to_hash(), addr_prefix);
            let mut providers = make_providers(
                addr_prefix,
                slip_44,
                chain_id,
                token.chain_hash,
            );
            scope_providers(&mut providers, token.chain_hash);
            let halted = resolve_halted(&providers, slip_44, chain_id);
            let names = provider_names(&providers);
            if !providers.is_empty() {
                eprintln!(
                    "[exchange-bootstrap] add provider_token symbol={} chain_hash={} addr_type={} providers={names}",
                    token.symbol,
                    token.chain_hash,
                    addr_prefix
                );
            }
            assets.entry(key).or_insert_with(|| ExchangeAsset {
                token: token.into(),
                providers,
                halted,
            });
        }
    }

    for wallet in core.wallets.iter() {
        for token in wallet.get_ftokens().map_err(|e| e.to_string())? {
            let addr_prefix = token.addr.prefix_type();
            let key = (token.chain_hash, token.addr.to_hash(), addr_prefix);
            match assets.get_mut(&key) {
                Some(existing) => {
                    existing.token.rate = token.rate;
                    for (&account_idx, balance) in &token.balances {
                        existing
                            .token
                            .balances
                            .entry(account_idx)
                            .or_insert_with(|| balance.to_string());
                    }
                }
                None => {
                    let Some(&(slip_44, chain_id)) = chain_meta.get(&token.chain_hash) else {
                        continue;
                    };
                    let mut providers = make_providers(
                        addr_prefix,
                        slip_44,
                        chain_id,
                        token.chain_hash,
                    );
                    scope_providers(&mut providers, token.chain_hash);
                    let halted = resolve_halted(&providers, slip_44, chain_id);
                    let names = provider_names(&providers);
                    if !providers.is_empty() {
                        eprintln!(
                            "[exchange-bootstrap] add wallet_token symbol={} chain_hash={} addr_type={} providers={names}",
                            token.symbol,
                            token.chain_hash,
                            addr_prefix
                        );
                    }
                    assets.insert(
                        key,
                        ExchangeAsset {
                            token: token.into(),
                            providers,
                            halted,
                        },
                    );
                }
            }
        }
    }

    let mut result: Vec<ExchangeAsset> = assets
        .into_values()
        .filter(|asset| !asset.providers.is_empty())
        .collect();
    result.sort_by(|a, b| compare_assets(a, b, active_chain_hash, &chain_rank));
    eprintln!(
        "[exchange-bootstrap] complete assets={}",
        result.len()
    );

    Ok(result)
}

/// Phase 2 — async provider validation. Runs every eager gate in parallel, pruning providers a
/// single probe proves dead. Lazy-only providers (Uniswap, PancakeSwap) are
/// validated lazily by the 10s quote loop instead. Returns the validated list and whether any
/// pruning actually occurred (caller skips redundant republish when `false`).
pub async fn validate_exchange_providers(
    mut assets: Vec<ExchangeAsset>,
) -> Result<(Vec<ExchangeAsset>, bool), String> {
    let changed = crate::models::exchange::gate::prune_unsupported(&mut assets).await;
    eprintln!("[exchange-validate] complete assets={} changed={changed}", assets.len());
    Ok((assets, changed))
}

pub async fn refresh_exchange_quotes(
    from: ExchangeAsset,
    to: ExchangeAsset,
    amount: String,
) -> Result<ExchangeAsset, String> {
    let from_addr = from.token.addr.as_str();
    let to_addr = to.token.addr.as_str();
    if let Some(provider) = from.providers.iter().find(|p| {
        p.is_wrap_unwrap(&from, &to, from_addr, to_addr)
            .unwrap_or(false)
    }) {
        let quote = ProviderQuote {
            amount_out: amount,
            permit_typed_data_json: None,
            is_wrap_unwrap: true,
        };
        let providers = vec![provider.clone().with_quote(quote)];
        return Ok(ExchangeAsset {
            token: from.token,
            providers,
            halted: from.halted,
        });
    }

    let from_token = from.token;
    let halted = from.halted;
    let handles: Vec<_> = from
        .providers
        .into_iter()
        .map(|provider| {
            let from_asset = ExchangeAsset {
                token: from_token.clone(),
                providers: Vec::new(),
                halted,
            };
            let to_asset = to.clone();
            let amount = amount.clone();
            zilpay::tokio::task::spawn(async move {
                let from_addr = from_asset.token.addr.clone();
                let to_addr = to_asset.token.addr.clone();
                let provider_name = provider.common().display_name.clone();
                match provider
                    .quote_info(
                        &from_asset,
                        &to_asset,
                        from_addr.as_str(),
                        to_addr.as_str(),
                        &amount,
                    )
                    .await
                {
                    Ok(quote) => Some(provider.with_quote(quote)),
                    Err(err) => {
                        eprintln!(
                            "[exchange-quotes] provider={provider_name} from_symbol={} to_symbol={} from_addr_type={} to_addr_type={} amount={} error={err}",
                            from_asset.token.symbol,
                            to_asset.token.symbol,
                            from_asset.token.addr_type,
                            to_asset.token.addr_type,
                            amount
                        );
                        Some(provider.without_quote())
                    }
                }
            })
        })
        .collect();

    let mut providers = Vec::with_capacity(handles.len());
    for handle in handles {
        if let Ok(Some(provider)) = handle.await {
            providers.push(provider);
        }
    }

    Ok(ExchangeAsset {
        token: from_token,
        providers,
        halted,
    })
}
