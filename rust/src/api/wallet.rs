use std::collections::HashMap;

use zilpay::background::bg_provider::ProvidersManagement;
use zilpay::background::bg_storage::StorageManagement;
use zilpay::errors::background::BackgroundError;
use zilpay::errors::token::TokenError;
use zilpay::errors::wallet::WalletErrors;
use zilpay::proto::address::Address;
use zilpay::proto::btc_utils::ByteCodec;
use zilpay::rpc::network_config::ChainConfig;
use zilpay::secrecy::zeroize::Zeroize;
use zilpay::secrecy::{ExposeSecret, SecretString};
use zilpay::token::ft::FToken;
use zilpay::wallet::bitcoin_wallet::BitcoinWallet;
use zilpay::wallet::wallet_crypto::WalletCrypto;
use zilpay::wallet::wallet_storage::StorageOperations;
use zilpay::wallet::wallet_types::WalletTypes;
pub use zilpay::{
    background::bg_wallet::WalletManagement, wallet::wallet_account::AccountManagement,
};
pub use zilpay::{
    background::{BackgroundBip39Params, BackgroundSKParams},
    crypto::bip49::{DerivationPath, DerivationType},
    proto::{pubkey::PubKey, secret_key::SecretKey},
};

use crate::models::btc_chain::AddressChainInfo;
use crate::models::ftoken::FTokenInfo;
use crate::models::keypair::KeyPairInfo;
use crate::models::provider::NetworkConfigInfo;
use crate::models::settings::WalletSettingsInfo;
use crate::utils::helpers::{
    handle, mutate_core, mutate_core_async, secretkey_from_provider, with_wallet,
};
use crate::{
    models::wallet::{Bip39DiscoveredAccountInfo, Bip39ScanChunkResultInfo, WalletInfo},
    utils::{errors::ServiceError, helpers::with_service},
};
use zilpay::background::bg_wallet::Bip39ScanChunkParams;

pub async fn get_wallets() -> Result<Vec<WalletInfo>, String> {
    with_service(|core| {
        let wallets = core
            .wallets
            .iter()
            .map(|w| w.try_into())
            .collect::<Result<Vec<WalletInfo>, WalletErrors>>()
            .map_err(BackgroundError::WalletError)?;

        Ok(wallets)
    })
    .await
    .map_err(Into::into)
}

pub struct Bip39AddWalletParams {
    pub password: String,
    pub mnemonic_str: String,
    pub mnemonic_check: bool,
    pub accounts: Vec<(usize, String)>,
    pub passphrase: String,
    pub wallet_name: String,
    pub biometric_type: String,
    pub chain_hash: u64,
    pub derivation_type: Option<u8>,
    pub restore_height: Option<u64>,
    pub is_restore: Option<bool>,
}

pub async fn add_bip39_wallet(
    params: Bip39AddWalletParams,
    wallet_settings: WalletSettingsInfo,
    additional_ftokens: Vec<FTokenInfo>,
) -> Result<String, String> {
    let Bip39AddWalletParams {
        password,
        mnemonic_str,
        mnemonic_check,
        accounts,
        passphrase,
        wallet_name,
        biometric_type,
        chain_hash,
        derivation_type,
        restore_height,
        is_restore,
    } = params;
    let derivation_type = derivation_type.unwrap_or(0);
    let is_restore = is_restore.unwrap_or(false);
    let ftokens = additional_ftokens
        .into_iter()
        .map(TryFrom::try_from)
        .collect::<Result<Vec<FToken>, TokenError>>()
        .map_err(ServiceError::TokenError)?;
    let wallet_settings = wallet_settings
        .try_into()
        .map_err(ServiceError::SettingsError)?;
    let password = SecretString::new(password.into());
    let secret_mnemonic_str = SecretString::new(mnemonic_str.into());
    let secret_passphrase = SecretString::new(passphrase.into());

    mutate_core_async(async move |core| {
        if derivation_type != 0 {
            core.add_monero_seed_wallet(zilpay::background::BackgroundMoneroSeedParams {
                ftokens,
                wallet_settings,
                chain_hash,
                password: &password,
                phrase: &secret_mnemonic_str,
                derivation_type,
                accounts: &accounts,
                wallet_name,
                biometric_type: biometric_type.into(),
                restore_height,
                is_restore,
            })
            .await
            .map_err(ServiceError::BackgroundError)?;
        } else {
            core.add_bip39_wallet(BackgroundBip39Params {
                ftokens,
                wallet_settings,
                mnemonic_check,
                chain_hash,
                password: &password,
                mnemonic_str: &secret_mnemonic_str,
                accounts: &accounts,
                passphrase: &secret_passphrase,
                wallet_name,
                biometric_type: biometric_type.into(),
            })
            .await
            .map_err(ServiceError::BackgroundError)?;

            let is_monero_primary = core
                .get_provider(chain_hash)
                .map(|p| p.config.slip_44 == zilpay::crypto::slip44::MONERO)
                .unwrap_or(false);
            if is_monero_primary || restore_height.is_some() {
                if let Some(wallet_idx) = core.wallets.len().checked_sub(1) {
                    let _ = core
                        .init_monero_wallet_restore_height(
                            wallet_idx,
                            chain_hash,
                            restore_height,
                            is_restore,
                        )
                        .await;
                }
            }
        }
        let wallet = core.wallets.last().ok_or(ServiceError::FailToSaveWallet)?;

        Ok(zilpay::alloy::hex::encode(wallet.wallet_address))
    })
    .await
    .map_err(Into::into)
}

pub async fn derive_monero_first_account(
    mnemonic_str: String,
    derivation_type: u8,
    primary_chain: NetworkConfigInfo,
) -> Result<Bip39DiscoveredAccountInfo, String> {
    let secret_mnemonic = SecretString::new(mnemonic_str.into());
    let primary_chain: ChainConfig = primary_chain.try_into().map_err(|e: zilpay::errors::network::NetworkErrors| e.to_string())?;

    with_service(move |core| {
        let account = core.derive_monero_first_account(
            &secret_mnemonic,
            derivation_type,
            &primary_chain,
        )?;
        Ok(account.into())
    })
    .await
    .map_err(Into::into)
}

pub struct AddSKWalletParams {
    pub sk: String,
    pub password: String,
    pub wallet_name: String,
    pub biometric_type: String,
    pub chain_hash: u64,
    pub bip_purpose: u32,
}

pub async fn add_sk_wallet(
    params: AddSKWalletParams,
    wallet_settings: WalletSettingsInfo,
    ftokens: Vec<FTokenInfo>,
) -> Result<String, String> {
    let AddSKWalletParams {
        sk,
        password,
        wallet_name,
        biometric_type,
        chain_hash,
        bip_purpose: _,
    } = params;
    let ftokens = ftokens
        .into_iter()
        .map(TryFrom::try_from)
        .collect::<Result<Vec<FToken>, TokenError>>()
        .map_err(ServiceError::TokenError)?;
    let core = handle()?;
    let provider = core
        .get_provider(chain_hash)
        .map_err(ServiceError::BackgroundError)?;
    let secret_key = secretkey_from_provider(&sk, &provider.config)?;
    let wallet_settings = wallet_settings
        .try_into()
        .map_err(ServiceError::SettingsError)?;
    let password = SecretString::new(password.into());

    drop(core);

    mutate_core_async(async move |core| {
        core.add_sk_wallet(BackgroundSKParams {
            ftokens,
            secret_key,
            chain_hash,
            wallet_name,
            biometric_type: biometric_type.into(),
            password: &password,
            wallet_settings,
        })
        .await
        .map_err(ServiceError::BackgroundError)?;
        let wallet = core.wallets.last().ok_or(ServiceError::FailToSaveWallet)?;

        Ok(zilpay::alloy::hex::encode(wallet.wallet_address))
    })
    .await
    .map_err(Into::into)
}

pub struct AddNextBip39AccountParams {
    pub wallet_index: usize,
    pub account_index: usize,
    pub name: String,
    pub passphrase: String,
    pub password: Option<String>,
}

pub async fn add_next_bip39_account(params: AddNextBip39AccountParams) -> Result<(), String> {
    let AddNextBip39AccountParams {
        wallet_index,
        account_index,
        name,
        passphrase,
        password,
    } = params;
    let core = handle()?;
    let password = password.map(|p| SecretString::new(p.into()));

    let seed = if let Some(mut pass) = password {
        let key = core
            .unlock_wallet_with_password(&pass, None, wallet_index)
            .await;
        pass.zeroize();

        key
    } else {
        core.unlock_wallet_with_session(wallet_index).await
    }
    .map_err(ServiceError::BackgroundError)?;

    let chains: Vec<ChainConfig> = core.get_providers().into_iter().map(|p| p.config).collect();
    let secret_passphrase = SecretString::new(passphrase.into());

    drop(core);

    mutate_core_async(async move |core| {
        let wallet = core
            .get_wallet_by_index(wallet_index)
            .map_err(ServiceError::BackgroundError)?;
        wallet
            .add_next_bip39_account(name, account_index, &secret_passphrase, &seed, &chains)
            .await
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

        Ok(())
    })
    .await
    .map_err(Into::into)
}

pub async fn select_account(wallet_index: usize, account_index: usize) -> Result<(), String> {
    with_wallet(wallet_index, |wallet| {
        wallet
            .select_account(account_index)
            .map_err(|e| ServiceError::AccountError(account_index, wallet_index, e))
    })
    .await
    .map_err(Into::into)
}

/// The active account's address on `chain_hash`'s chain — the cross-chain swap recipient
/// (self) on the destination chain. Returns the canonical per-chain string (`auto_format`),
/// the same form `AccountInfo.addr` / `FTokenInfo.addr` use.
pub async fn get_account_address_for_chain(
    wallet_index: usize,
    account_index: usize,
    chain_hash: u64,
) -> Result<String, String> {
    with_service(|core| {
        let slip44 = core
            .get_provider(chain_hash)
            .map_err(ServiceError::BackgroundError)?
            .config
            .slip_44;
        let wallet = core
            .get_wallet_by_index(wallet_index)
            .map_err(ServiceError::BackgroundError)?;
        let data = wallet
            .get_wallet_data()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
        let account = data
            .get_account_for_slip44(slip44, account_index)
            .map_err(|e| ServiceError::AccountError(account_index, wallet_index, e))?;

        Ok(account.addr.auto_format())
    })
    .await
    .map_err(Into::into)
}

pub async fn change_account_name(
    wallet_index: usize,
    account_index: usize,
    new_name: String,
) -> Result<(), String> {
    with_wallet(wallet_index, |wallet| {
        let mut data = wallet
            .get_wallet_data()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
        let acc = data
            .get_mut_account(account_index)
            .map_err(|e| ServiceError::AccountError(account_index, wallet_index, e))?;

        acc.name = new_name;

        wallet
            .save_wallet_data(&data)
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

        Ok(())
    })
    .await
    .map_err(Into::into)
}

pub async fn change_wallet_name(wallet_index: usize, new_name: String) -> Result<(), String> {
    with_wallet(wallet_index, |wallet| {
        let mut data = wallet
            .get_wallet_data()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

        data.wallet_name = new_name;

        wallet
            .save_wallet_data(&data)
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

        Ok(())
    })
    .await
    .map_err(Into::into)
}

pub async fn delete_wallet(wallet_index: usize, password: Option<String>) -> Result<(), String> {
    let core = handle()?;
    let wallet = core
        .get_wallet_by_index(wallet_index)
        .map_err(ServiceError::BackgroundError)?;
    let wallet_data = wallet
        .get_wallet_data()
        .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

    if !matches!(wallet_data.wallet_type, WalletTypes::Ledger(_)) {
        let password = password.map(|p| SecretString::new(p.into()));

        if let Some(mut pass) = password {
            let key = core
                .unlock_wallet_with_password(&pass, None, wallet_index)
                .await;

            pass.zeroize();

            key
        } else {
            core.unlock_wallet_with_session(wallet_index).await
        }
        .map_err(ServiceError::BackgroundError)?;
    }

    drop(core);

    mutate_core(|core| {
        core.delete_wallet(wallet_index)
            .map_err(ServiceError::BackgroundError)
    })
    .await
    .map_err(Into::into)
}

pub async fn delete_account(wallet_index: usize, account_index: usize) -> Result<(), String> {
    with_wallet(wallet_index, |wallet| {
        wallet
            .delete_account(account_index)
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

        Ok(())
    })
    .await
    .map_err(Into::into)
}

pub async fn set_biometric(
    wallet_index: usize,
    password: Option<String>,
    new_biometric_type: String,
) -> Result<(), String> {
    let core = handle()?;
    let password = password.map(|p| SecretString::new(p.into()));

    core.set_biometric(password.as_ref(), wallet_index, new_biometric_type.into())
        .await
        .map_err(ServiceError::BackgroundError)?;

    Ok(())
}

pub async fn reveal_keypair(
    wallet_index: usize,
    account_index: usize,
    password: String,
    passphrase: Option<String>,
) -> Result<KeyPairInfo, String> {
    let core = handle()?;
    let password = SecretString::new(password.into());
    let seed = core
        .unlock_wallet_with_password(&password, None, wallet_index)
        .await
        .map_err(ServiceError::BackgroundError)?;
    let wallet = core
        .get_wallet_by_index(wallet_index)
        .map_err(ServiceError::BackgroundError)?;
    let secret_passphrase = SecretString::new(passphrase.unwrap_or_default().into());
    let keypair = wallet
        .reveal_keypair(account_index, &seed, &secret_passphrase)
        .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

    Ok(keypair.into())
}

pub async fn reveal_bip39_phrase(
    wallet_index: usize,
    password: String,
    _passphrase: Option<String>,
) -> Result<String, String> {
    let core = handle()?;
    let password = SecretString::new(password.into());
    let seed = core
        .unlock_wallet_with_password(&password, None, wallet_index)
        .await
        .map_err(ServiceError::BackgroundError)?;
    let wallet = core
        .get_wallet_by_index(wallet_index)
        .map_err(ServiceError::BackgroundError)?;
    let phrase = wallet
        .reveal_phrase_string(&seed)
        .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

    Ok(phrase.expose_secret().to_string())
}

pub async fn zilliqa_swap_chain(wallet_index: usize, account_index: usize) -> Result<(), String> {
    with_service(|core| {
        core.swap_zilliqa_chain(wallet_index, account_index)?;

        Ok(())
    })
    .await
    .map_err(Into::into)
}

pub async fn zilliqa_get_bech32_base16_address(
    wallet_index: usize,
    account_index: usize,
) -> Result<(String, String), String> {
    with_service(|core| {
        let wallet = core.get_wallet_by_index(wallet_index)?;
        let data = wallet
            .get_wallet_data()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
        let account = data
            .get_account(account_index)
            .map_err(|e| ServiceError::AccountError(account_index, wallet_index, e))?;

        match account.pub_key.as_ref() {
            Some(PubKey::Secp256k1Sha256(_)) => Ok((
                account.addr.get_zil_bech32().unwrap_or_default(),
                account.addr.get_zil_check_sum_addr().unwrap_or_default(),
            )),
            Some(PubKey::Secp256k1Keccak256(pk)) => {
                let addr_result = PubKey::Secp256k1Sha256(*pk)
                    .get_addr()
                    .map(|addr| {
                        (
                            addr.get_zil_bech32().unwrap_or_default(),
                            addr.get_zil_check_sum_addr().unwrap_or_default(),
                        )
                    })
                    .map_err(|_| ServiceError::DecodePublicKey)?;

                Ok(addr_result)
            }
            _ => Err(ServiceError::DecodePublicKey),
        }
    })
    .await
    .map_err(Into::into)
}

pub async fn get_zil_eth_checksum_addresses(wallet_index: usize) -> Result<Vec<String>, String> {
    with_wallet(wallet_index, |wallet| {
        let data = wallet
            .get_wallet_data()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
        let accounts = data
            .get_accounts()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
        let addresses = accounts
            .iter()
            .filter_map(|a| match a.pub_key.as_ref() {
                Some(PubKey::Secp256k1Sha256(pk)) => PubKey::Secp256k1Keccak256(*pk)
                    .get_addr()
                    .ok()
                    .and_then(|a| a.to_eth_checksummed().ok()),
                Some(PubKey::Secp256k1Keccak256(_)) => a.addr.to_eth_checksummed().ok(),
                _ => None,
            })
            .collect::<Vec<String>>();

        Ok(addresses)
    })
    .await
    .map_err(Into::into)
}

pub async fn get_zil_bech32_addresses(wallet_index: usize) -> Result<Vec<String>, String> {
    with_wallet(wallet_index, |wallet| {
        let data = wallet
            .get_wallet_data()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
        let accounts = data
            .get_accounts()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
        let addresses = accounts
            .iter()
            .filter_map(|a| match a.pub_key.as_ref() {
                Some(PubKey::Secp256k1Sha256(_)) => a.addr.get_zil_bech32().ok(),
                Some(PubKey::Secp256k1Keccak256(pk)) => PubKey::Secp256k1Sha256(*pk)
                    .get_addr()
                    .ok()
                    .and_then(|addr| addr.get_zil_bech32().ok()),
                _ => None,
            })
            .collect::<Vec<String>>();

        Ok(addresses)
    })
    .await
    .map_err(Into::into)
}

pub fn zilliqa_legacy_base16_to_bech32(base16: String) -> Result<String, String> {
    let addr = Address::from_zil_base16(&base16).map_err(|e| e.to_string())?;

    Ok(addr.get_zil_bech32().unwrap_or_default())
}

pub async fn zilliqa_get_n_format(
    wallet_index: usize,
    account_index: usize,
) -> Result<String, String> {
    with_wallet(wallet_index, |wallet| {
        let data = wallet
            .get_wallet_data()
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;
        let account = data
            .get_account(account_index)
            .map_err(|e| ServiceError::AccountError(account_index, wallet_index, e))?;

        let address = match account.pub_key.as_ref() {
            Some(PubKey::Secp256k1Sha256(pk)) => PubKey::Secp256k1Keccak256(*pk)
                .get_addr()
                .ok()
                .and_then(|a| a.to_eth_checksummed().ok()),
            Some(PubKey::Secp256k1Keccak256(pk)) => PubKey::Secp256k1Keccak256(*pk)
                .get_addr()
                .ok()
                .and_then(|a| a.get_zil_bech32().ok()),
            _ => None,
        }
        .ok_or(ServiceError::AccountTypeNotValid)?;

        Ok(address)
    })
    .await
    .map_err(Into::into)
}

pub async fn get_btc_addresses(
    wallet_index: usize,
    account_index: usize,
    chain_hash: u64,
) -> Result<HashMap<u8, AddressChainInfo>, String> {
    with_wallet(wallet_index, |wallet| {
        let chains = wallet
            .get_btc_addresses(account_index, chain_hash)
            .map_err(|e| ServiceError::WalletError(wallet_index, e))?;

        Ok(chains
            .into_iter()
            .map(|(addr_type, chain)| (addr_type.to_byte(), chain.into()))
            .collect())
    })
    .await
    .map_err(Into::into)
}

pub async fn make_keystore_file(wallet_index: usize, password: String) -> Result<Vec<u8>, String> {
    let core = handle()?;
    let password = SecretString::new(password.into());

    let keystore_bytes = core
        .get_keystore(wallet_index, &password)
        .await
        .map_err(ServiceError::BackgroundError)?;
    Ok(keystore_bytes)
}

pub async fn restore_from_keystore(
    keystore_bytes: Vec<u8>,
    password: String,
    biometric_type: String,
) -> Result<String, String> {
    let password = SecretString::new(password.into());
    let wallet_address = mutate_core_async(async |core| {
        core.load_keystore(keystore_bytes, &password, biometric_type.into())
            .await
            .map_err(ServiceError::BackgroundError)?;
        let wallet = core.wallets.last().ok_or(ServiceError::FailToSaveWallet)?;

        Ok(zilpay::alloy::hex::encode(wallet.wallet_address))
    })
    .await?;

    Ok(wallet_address)
}

pub async fn derive_bip39_first_account(
    mnemonic_str: String,
    passphrase: String,
    mnemonic_check: bool,
    primary_chain: NetworkConfigInfo,
    chains: Vec<NetworkConfigInfo>,
) -> Result<Bip39DiscoveredAccountInfo, String> {
    let core = handle().map_err(String::from)?;
    let primary_config =
        ChainConfig::try_from(primary_chain).map_err(ServiceError::NetworkErrors)?;
    let chain_configs: Vec<ChainConfig> = chains
        .into_iter()
        .map(ChainConfig::try_from)
        .collect::<Result<Vec<_>, _>>()
        .map_err(ServiceError::NetworkErrors)?;
    let mnemonic_secret = SecretString::new(mnemonic_str.into());
    let passphrase_secret = SecretString::new(passphrase.into());

    let account = core
        .derive_bip39_first_account(
            &mnemonic_secret,
            &passphrase_secret,
            mnemonic_check,
            &primary_config,
            &chain_configs,
        )
        .map_err(ServiceError::BackgroundError)?;

    Ok(account.into())
}

pub async fn scan_bip39_accounts_chunk(
    mnemonic_str: String,
    passphrase: String,
    mnemonic_check: bool,
    primary_chain: NetworkConfigInfo,
    chains: Vec<NetworkConfigInfo>,
    start_index: u32,
    count: u32,
    total_target: u32,
) -> Result<Bip39ScanChunkResultInfo, String> {
    let core = handle().map_err(String::from)?;
    let primary_config =
        ChainConfig::try_from(primary_chain).map_err(ServiceError::NetworkErrors)?;
    let chain_configs: Vec<ChainConfig> = chains
        .into_iter()
        .map(ChainConfig::try_from)
        .collect::<Result<Vec<_>, _>>()
        .map_err(ServiceError::NetworkErrors)?;
    let mnemonic_secret = SecretString::new(mnemonic_str.into());
    let passphrase_secret = SecretString::new(passphrase.into());

    let res = core
        .scan_bip39_accounts_chunk(Bip39ScanChunkParams {
            mnemonic_str: &mnemonic_secret,
            passphrase: &passphrase_secret,
            mnemonic_check,
            primary_chain: &primary_config,
            chains: &chain_configs,
            start_index,
            count,
            total_target,
        })
        .await
        .map_err(ServiceError::BackgroundError)?;

    Ok(res.into())
}

