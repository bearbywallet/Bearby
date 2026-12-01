use crate::{
    models::provider::NetworkConfigInfo,
    utils::{
        errors::ServiceError,
        helpers::{handle, with_service},
    },
};
use zilpay::serde_json::Value;
pub use zilpay::settings::{
    notifications::NotificationState,
    theme::{Appearances, Theme},
};
use zilpay::{background::bg_provider::ProvidersManagement, network::provider::NetworkProvider};
pub use zilpay::{
    background::bg_settings::SettingsManagement, wallet::wallet_storage::StorageOperations,
};

pub async fn get_networks(
    mainnet_json: String,
    testnet_json: String,
) -> Result<(Vec<NetworkConfigInfo>, Vec<NetworkConfigInfo>), String> {
    let providers_mainnet = get_chains_providers_from_json(mainnet_json)?;
    let providers_testnet = get_chains_providers_from_json(testnet_json)?;

    with_service(|core| {
        let mut configs: Vec<_> = providers_mainnet
            .iter()
            .map(|n| n.clone().try_into())
            .collect::<Result<Vec<_>, _>>()?;
        let testnet_configs: Vec<_> = providers_testnet
            .iter()
            .map(|n| n.clone().try_into())
            .collect::<Result<Vec<_>, _>>()?;
        configs.extend(testnet_configs);

        core.add_batch_providers(configs)?;

        Ok(())
    })
    .await
    .map_err(|e: ServiceError| e.to_string())?;

    Ok((providers_mainnet, providers_testnet))
}

pub async fn get_providers() -> Result<Vec<NetworkConfigInfo>, String> {
    with_service(|core| {
        let providers = core.get_providers();

        Ok(providers
            .into_iter()
            .map(|p| p.config.into())
            .collect::<Vec<NetworkConfigInfo>>())
    })
    .await
    .map_err(Into::into)
}

pub async fn get_provider(chain_hash: u64) -> Result<NetworkConfigInfo, String> {
    with_service(|core| {
        let provider = core.get_provider(chain_hash)?;

        Ok(provider.config.into())
    })
    .await
    .map_err(Into::into)
}

pub async fn provider_req_proxy(payload: String, chain_hash: u64) -> Result<String, String> {
    let core = handle()?;
    let provider = core
        .get_provider(chain_hash)
        .map_err(ServiceError::BackgroundError)?;

    let res = provider
        .proxy_req(payload)
        .await
        .map_err(ServiceError::NetworkErrors)?;

    Ok(res.to_string())
}

pub async fn add_provider(provider_config: NetworkConfigInfo) -> Result<u64, String> {
    with_service(|core| {
        let config = provider_config.try_into()?;
        let hash = core.add_provider(config)?;

        Ok(hash)
    })
    .await
    .map_err(Into::into)
}

pub async fn remove_provider(chain_hash: u64) -> Result<(), String> {
    with_service(|core| {
        core.remvoe_provider(chain_hash)?;

        Ok(())
    })
    .await
    .map_err(Into::into)
}

pub async fn add_providers_list(provider_config: Vec<NetworkConfigInfo>) -> Result<(), String> {
    with_service(|core| {
        let mut providers = core.get_providers();

        for new_provider in &provider_config {
            providers.retain(|p| p.config.chain_id() != new_provider.chain_id);
        }

        for new_conf in provider_config {
            let new_provider = NetworkProvider::new(new_conf.try_into()?);

            providers.push(new_provider);
        }

        core.update_providers(providers)?;

        Ok(())
    })
    .await
    .map_err(Into::into)
}

pub async fn create_or_update_chain(provider_config: NetworkConfigInfo) -> Result<(), String> {
    with_service(|core| {
        let mut new_chain = provider_config;

        new_chain.ftokens.iter_mut().for_each(|t| {
            t.chain_hash = new_chain.chain_hash;
        });

        let mut providers = core.get_providers();
        let existing_provider_index = providers
            .iter()
            .position(|p| p.config.hash() == new_chain.chain_hash);

        match existing_provider_index {
            Some(index) => {
                providers[index].config = new_chain.try_into()?;
                core.update_providers(providers)?;
            }
            None => {
                core.add_provider(new_chain.try_into()?)?;
            }
        }

        Ok(())
    })
    .await
    .map_err(Into::into)
}

pub async fn select_accounts_chain(wallet_index: usize, chain_hash: u64) -> Result<(), String> {
    let core = handle()?;

    core.select_accounts_chain(wallet_index, chain_hash)
        .await
        .map_err(ServiceError::BackgroundError)
        .map_err(Into::into)
}

pub fn get_chains_providers_from_json(json_str: String) -> Result<Vec<NetworkConfigInfo>, String> {
    let json_value_list: Value =
        zilpay::serde_json::from_str(&json_str).map_err(|e| e.to_string())?;

    let chains = json_value_list
        .as_array()
        .ok_or(ServiceError::SerdeSerror("json shoud be array".to_string()))?
        .iter()
        .map(NetworkConfigInfo::from_json_value)
        .collect::<Result<Vec<NetworkConfigInfo>, ServiceError>>()?;

    Ok(chains)
}

#[cfg(test)]
mod provider_tests {
    use std::fs;
    use std::path::Path;

    use crate::api::provider::get_chains_providers_from_json;

    #[test]
    fn test_mainnet_chains_parse_count() {
        let path = Path::new("../assets/chains/mainnet-chains.json");
        let content = fs::read_to_string(path).unwrap();
        let providers = get_chains_providers_from_json(content).unwrap();

        assert_eq!(providers.len(), 13);
    }

    #[test]
    fn test_testnet_chains_parse_including_monero_and_seeds() {
        use crate::api::methods::{
            gen_monero_legacy_words, gen_polyseed_words, get_monero_legacy_wordlist,
        };
        use crate::api::utils::{monero_legacy_checksum_valid, polyseed_checksum_valid};
        use zilpay::monero_address::Network as MoneroNetwork;
        use zilpay::rpc::network_config::ChainConfig;

        let path = Path::new("../assets/chains/testnet-chains.json");
        let content = fs::read_to_string(path).unwrap();
        let providers = get_chains_providers_from_json(content).unwrap();

        let xmr = providers
            .iter()
            .find(|p| p.name == "Monero Stagenet")
            .expect("Monero Stagenet must exist in testnet-chains.json");
        assert_eq!(xmr.slip_44, 128);
        assert_eq!(xmr.chain, "XMR");
        assert_eq!(xmr.testnet, Some(true));
        assert_eq!(xmr.chain_ids, vec![2, 0]);
        assert_eq!(xmr.ftokens.len(), 1);
        assert_eq!(xmr.ftokens[0].symbol, "sXMR");
        assert_eq!(xmr.ftokens[0].decimals, 12);
        assert_eq!(xmr.ftokens[0].addr_type, 5);

        let chain_cfg: ChainConfig = xmr.clone().try_into().unwrap();
        assert_eq!(chain_cfg.monero_network(), Some(MoneroNetwork::Stagenet));

        let poly = gen_polyseed_words().unwrap();
        let mut poly_words: Vec<&str> = poly.split_whitespace().collect();
        assert_eq!(poly_words.len(), 16);
        assert!(polyseed_checksum_valid(poly.clone()));
        poly_words[0] = if poly_words[0] == "abandon" {
            "ability"
        } else {
            "abandon"
        };
        assert!(!polyseed_checksum_valid(poly_words.join(" ")));

        let legacy = gen_monero_legacy_words().unwrap();
        assert_eq!(legacy.split_whitespace().count(), 25);
        assert!(monero_legacy_checksum_valid(legacy));
        assert_eq!(get_monero_legacy_wordlist().len(), 1626);
    }
}
