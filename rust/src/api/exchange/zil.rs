use std::sync::Arc;

use flutter_rust_bridge::frb;
use zilpay::background::bg_provider::ProvidersManagement;
use zilpay::network::evm::RequiredTxParams;
use zilpay::proto::tx::{TransactionMetadata, TransactionRequest};
use zilpay::proto::zil_tx::ZILTransactionRequest;

use crate::utils::errors::ServiceError;

/// Probe gas for Zilliqa nonce estimation, not a swap.
const ESTIMATE_GAS: u64 = 7_000;

#[frb(ignore)]
pub(super) async fn estimate_zil_params(
    core: &Arc<zilpay::background::Background>,
    chain_hash: u64,
    signer: &zilpay::proto::address::Address,
) -> Result<RequiredTxParams, ServiceError> {
    let chain = core
        .get_provider(chain_hash)
        .map_err(ServiceError::BackgroundError)?;
    let sample = TransactionRequest::Zilliqa((
        ZILTransactionRequest {
            chain_id: 0,
            nonce: 0,
            gas_price: 0,
            gas_limit: ESTIMATE_GAS,
            to_addr: signer.clone(),
            amount: 0,
            code: Vec::with_capacity(0),
            data: Vec::with_capacity(0),
        },
        TransactionMetadata {
            chain_hash,
            ..Default::default()
        },
    ));
    chain
        .estimate_params_batch(&sample, signer, 4, None)
        .await
        .map_err(ServiceError::NetworkErrors)
}
