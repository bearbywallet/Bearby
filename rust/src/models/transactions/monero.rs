use zilpay::errors::tx::TransactionErrors;
use zilpay::proto::monero_tx::{MoneroHistoryTransaction, MoneroTxRequest};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TransactionMoneroInfo {
    pub from: String,
    pub to: String,
    /// Transfer amount in piconero (decimal string).
    pub amount: String,
    /// Estimated/required fee in piconero (decimal string).
    pub fee: String,
    /// Change amount in piconero (decimal string).
    pub change_amount: String,
    pub is_sweep: bool,
    pub priority: u8,
    pub fee_per_weight: u64,
    pub quantization_mask: u64,
    pub serialized_inputs: Vec<Vec<u8>>,
    pub account_index: usize,
    pub subaddress_major: Option<u32>,
    pub subaddress_minor: Option<u32>,
    pub network: u8,
}

impl From<MoneroTxRequest> for TransactionMoneroInfo {
    fn from(tx: MoneroTxRequest) -> Self {
        let (subaddress_major, subaddress_minor) = match tx.subaddress {
            Some((maj, min)) => (Some(maj), Some(min)),
            None => (None, None),
        };
        Self {
            from: tx.from,
            to: tx.to,
            amount: tx.amount.to_string(),
            fee: tx.fee.to_string(),
            change_amount: tx.change_amount.to_string(),
            is_sweep: tx.is_sweep,
            priority: tx.priority,
            fee_per_weight: tx.fee_per_weight,
            quantization_mask: tx.quantization_mask,
            serialized_inputs: tx.serialized_inputs,
            account_index: tx.account_index,
            subaddress_major,
            subaddress_minor,
            network: tx.network,
        }
    }
}

impl TryFrom<TransactionMoneroInfo> for MoneroTxRequest {
    type Error = TransactionErrors;

    fn try_from(info: TransactionMoneroInfo) -> Result<Self, Self::Error> {
        let amount = info
            .amount
            .parse::<u64>()
            .map_err(|e| TransactionErrors::ConvertTxError(format!("Invalid Monero amount: {e}")))?;
        let fee = info
            .fee
            .parse::<u64>()
            .map_err(|e| TransactionErrors::ConvertTxError(format!("Invalid Monero fee: {e}")))?;
        let change_amount = info.change_amount.parse::<u64>().map_err(|e| {
            TransactionErrors::ConvertTxError(format!("Invalid Monero change_amount: {e}"))
        })?;
        let subaddress = match (info.subaddress_major, info.subaddress_minor) {
            (Some(maj), Some(min)) => Some((maj, min)),
            _ => None,
        };

        Ok(MoneroTxRequest {
            from: info.from,
            to: info.to,
            amount,
            fee,
            change_amount,
            is_sweep: info.is_sweep,
            priority: info.priority,
            fee_per_weight: info.fee_per_weight,
            quantization_mask: info.quantization_mask,
            serialized_inputs: info.serialized_inputs,
            account_index: info.account_index,
            subaddress,
            network: info.network,
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MoneroHistoryInfo {
    pub tx_hash: String,
    pub from: String,
    pub to: String,
    pub amount: String,
    pub fee: String,
    pub block_number: u64,
    pub is_incoming: bool,
    pub payment_id: Option<String>,
}

impl From<MoneroHistoryTransaction> for MoneroHistoryInfo {
    fn from(tx: MoneroHistoryTransaction) -> Self {
        Self {
            tx_hash: tx.tx_hash,
            from: tx.from,
            to: tx.to,
            amount: tx.amount,
            fee: tx.fee,
            block_number: tx.block_number,
            is_incoming: tx.is_incoming,
            payment_id: tx.payment_id,
        }
    }
}
