pub mod cowswap;
pub mod gate;
pub mod pancakeswap;
pub mod relay;
pub mod sunswap;
pub mod uniswap;
pub mod univ_router;

use std::borrow::Cow;
use std::str::FromStr;

use flutter_rust_bridge::frb;
use zilpay::alloy::primitives::Address as AlloyAddress;
use zilpay::crypto::slip44::{TRON, ZILLIQA};

use super::ftoken::FTokenInfo;
use super::transactions::base_token::BaseTokenInfo;
use super::transactions::request::TransactionRequestInfo;

pub use cowswap::CowMeta;
pub use pancakeswap::PancakeMeta;
pub use relay::RelayMeta;
pub use sunswap::SunSwapMeta;
pub use uniswap::UniswapMeta;
pub use univ_router::{PreparedSwap, RouterConfig};

/// Canonical Bearby platform fee recipient and basis points (100 bps = 1.00%).
pub const APP_FEE_RECIPIENT: &str = "0x74d35b31ed6b31818331bc28fe343669126f152f";
pub const APP_FEE_BPS: u32 = 100;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AppFeeConfig {
    pub recipient: &'static str,
    pub bps: u32,
}

impl AppFeeConfig {
    #[frb(ignore)]
    pub const fn default_fee() -> Self {
        Self {
            recipient: APP_FEE_RECIPIENT,
            bps: APP_FEE_BPS,
        }
    }
}

/// Unified chain + account context shared by every provider variant.
/// Participates in Hash/Eq/Ord and forms the provider identity key.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ProviderCommon {
    pub chain_hash: u64,
    pub chain_id: u64,
    pub slip44: u32,
    pub account_addr: String,
    pub icon_asset: String,
    pub display_name: String,
}

/// Per-provider quote result populated by quote refresh.
/// Excluded from provider identity by the meta type implementations.
#[derive(Debug, Clone)]
pub struct ProviderQuote {
    pub amount_out: String,
    pub permit_typed_data_json: Option<String>,
    pub is_wrap_unwrap: bool,
}

macro_rules! identity_from_common {
    ($ty:ty) => {
        impl PartialEq for $ty {
            fn eq(&self, other: &Self) -> bool {
                self.common == other.common
            }
        }
        impl Eq for $ty {}
        impl std::hash::Hash for $ty {
            fn hash<H: std::hash::Hasher>(&self, state: &mut H) {
                self.common.hash(state);
            }
        }
        impl PartialOrd for $ty {
            fn partial_cmp(&self, other: &Self) -> Option<std::cmp::Ordering> {
                Some(self.cmp(other))
            }
        }
        impl Ord for $ty {
            fn cmp(&self, other: &Self) -> std::cmp::Ordering {
                self.common.cmp(&other.common)
            }
        }
    };
}

identity_from_common!(RelayMeta);
identity_from_common!(UniswapMeta);
identity_from_common!(PancakeMeta);
identity_from_common!(SunSwapMeta);
identity_from_common!(CowMeta);

#[derive(Debug, PartialEq, PartialOrd, Eq, Hash, Clone)]
pub enum ExchangeProvider {
    Relay(RelayMeta),
    Uniswap(UniswapMeta),
    PancakeSwap(PancakeMeta),
    SunSwap(SunSwapMeta),
    CowSwap(CowMeta),
}

impl ExchangeProvider {
    /// `true` for bridge providers that can route across chains (Relay).
    /// `false` for same-chain DEX providers (Uniswap, PancakeSwap, SunSwap, CowSwap).
    #[frb(ignore)]
    pub const fn is_bridge(&self) -> bool {
        match self {
            Self::Relay(_) => true,
            Self::Uniswap(_) | Self::PancakeSwap(_) | Self::SunSwap(_) | Self::CowSwap(_) => false,
        }
    }

    #[frb(ignore)]
    pub fn common(&self) -> &ProviderCommon {
        match self {
            Self::Relay(m) => &m.common,
            Self::Uniswap(m) => &m.common,
            Self::PancakeSwap(m) => &m.common,
            Self::SunSwap(m) => &m.common,
            Self::CowSwap(m) => &m.common,
        }
    }

    #[frb(ignore)]
    pub fn quote(&self) -> Option<&ProviderQuote> {
        match self {
            Self::Relay(m) => m.quote.as_ref(),
            Self::Uniswap(m) => m.quote.as_ref(),
            Self::PancakeSwap(m) => m.quote.as_ref(),
            Self::SunSwap(m) => m.quote.as_ref(),
            Self::CowSwap(m) => m.quote.as_ref(),
        }
    }

    #[frb(ignore)]
    fn set_quote(self, quote: Option<ProviderQuote>) -> Self {
        match self {
            Self::Relay(mut m) => {
                m.quote = quote;
                Self::Relay(m)
            }
            Self::Uniswap(mut m) => {
                m.quote = quote;
                Self::Uniswap(m)
            }
            Self::PancakeSwap(mut m) => {
                m.quote = quote;
                Self::PancakeSwap(m)
            }
            Self::SunSwap(mut m) => {
                m.quote = quote;
                Self::SunSwap(m)
            }
            Self::CowSwap(mut m) => {
                m.quote = quote;
                Self::CowSwap(m)
            }
        }
    }

    #[frb(ignore)]
    pub fn with_quote(self, quote: ProviderQuote) -> Self {
        self.set_quote(Some(quote))
    }

    #[frb(ignore)]
    pub fn without_quote(self) -> Self {
        self.set_quote(None)
    }

    #[frb(ignore)]
    pub fn default_slippage_bps(&self) -> u32 {
        match self {
            Self::Uniswap(m) => m.cfg.default_slippage_bps,
            Self::PancakeSwap(m) => m.cfg.default_slippage_bps,
            Self::SunSwap(m) => m.cfg.default_slippage_bps,
            Self::Relay(m) => m.cfg.default_slippage_bps,
            Self::CowSwap(m) => m.cfg.default_slippage_bps,
        }
    }

    #[frb(ignore)]
    pub fn supports_price_protection(&self) -> bool {
        match self {
            Self::Uniswap(m) => m.cfg.supports_price_protection,
            Self::PancakeSwap(m) => m.cfg.supports_price_protection,
            Self::SunSwap(m) => m.cfg.supports_price_protection,
            Self::Relay(m) => m.cfg.supports_price_protection,
            Self::CowSwap(m) => m.cfg.supports_price_protection,
        }
    }

    #[frb(ignore)]
    pub fn is_support(&self, addr_type: u8, slip44: u32, chain_id: u64) -> bool {
        match self {
            Self::Relay(_) => {
                relay::relay_chain_id(addr_type, chain_id).is_some_and(relay::is_supported_chain)
            }
            Self::Uniswap(_) => {
                addr_type == 1 && slip44 != ZILLIQA && uniswap::is_supported_chain(chain_id)
            }
            Self::PancakeSwap(_) => {
                addr_type == 1 && slip44 != ZILLIQA && pancakeswap::is_supported_chain(chain_id)
            }
            Self::SunSwap(_) => addr_type == 4 && slip44 == TRON,
            Self::CowSwap(_) => {
                addr_type == 1 && slip44 != ZILLIQA && cowswap::is_supported_chain(chain_id)
            }
        }
    }

    #[frb(ignore)]
    pub const fn is_relay(&self) -> bool {
        match self {
            Self::Relay(_) => true,
            Self::Uniswap(_) | Self::PancakeSwap(_) | Self::SunSwap(_) | Self::CowSwap(_) => false,
        }
    }

    #[frb(ignore)]
    pub fn is_wrap_unwrap(
        &self,
        from: &ExchangeAsset,
        to: &ExchangeAsset,
        from_asset: &str,
        to_asset: &str,
    ) -> Result<bool, String> {
        if from.token.chain_hash != to.token.chain_hash {
            return Ok(false);
        }
        match self {
            Self::Uniswap(_) | Self::PancakeSwap(_) => {
                let cfg = self
                    .router_config()
                    .ok_or_else(|| "no engine".to_string())??;
                univ_router::is_wrap_unwrap(&cfg, from_asset, to_asset, from.token.native)
            }
            Self::SunSwap(meta) => sunswap::is_wrap_unwrap(meta, from, to, from_asset, to_asset),
            Self::CowSwap(meta) => cowswap::is_wrap_unwrap(meta, from, to, from_asset, to_asset),
            Self::Relay(_) => Ok(false),
        }
    }

    #[frb(ignore)]
    pub async fn quote_info(
        &self,
        from: &ExchangeAsset,
        to: &ExchangeAsset,
        from_asset: &str,
        to_asset: &str,
        amount: &str,
    ) -> Result<ProviderQuote, String> {
        let destination: Cow<'_, str> = match self {
            Self::Relay(_) => to
                .providers
                .iter()
                .find_map(|p| {
                    (p.common().chain_hash == to.token.chain_hash)
                        .then(|| Cow::Owned(p.common().account_addr.clone()))
                })
                .unwrap_or_else(|| Cow::Borrowed(self.common().account_addr.as_str())),
            Self::Uniswap(_) | Self::PancakeSwap(_) | Self::SunSwap(_) | Self::CowSwap(_) => {
                Cow::Borrowed(self.common().account_addr.as_str())
            }
        };

        match self {
            Self::Uniswap(_) | Self::PancakeSwap(_) => {
                if from.token.chain_hash != to.token.chain_hash {
                    return Err("cross-chain swap not supported".to_string());
                }
                let cfg = self
                    .router_config()
                    .ok_or_else(|| "no engine".to_string())??;
                univ_router::router_quote_info(
                    &cfg,
                    from,
                    from_asset,
                    to_asset,
                    amount,
                    destination.as_ref(),
                )
                .await
            }
            Self::Relay(meta) => relay::relay_quote_info(meta, from, to, amount).await,
            Self::SunSwap(meta) => {
                sunswap::sunswap_quote_info(meta, from, to, from_asset, to_asset, amount).await
            }
            Self::CowSwap(meta) => {
                cowswap::cowswap_quote_info(meta, from, to, from_asset, to_asset, amount).await
            }
        }
    }

    #[frb(ignore)]
    pub async fn check_approval(
        &self,
        from: &ExchangeAsset,
        to: &ExchangeAsset,
        amount: &str,
        approve_title: String,
    ) -> Result<Option<TransactionRequestInfo>, String> {
        let common = self.common();
        let chain_hash = common.chain_hash;
        let icon = common.icon_asset.clone();
        match self {
            Self::Uniswap(_) | Self::PancakeSwap(_) => {
                if from.token.native {
                    return Ok(None);
                }
                let swapper =
                    AlloyAddress::from_str(&common.account_addr).map_err(|e| e.to_string())?;
                let cfg = self
                    .router_config()
                    .ok_or_else(|| "no engine".to_string())??;
                univ_router::router_check_approval(
                    &cfg,
                    swapper,
                    chain_hash,
                    from.token.addr.as_str(),
                    amount,
                    approve_title,
                    icon,
                )
                .await
            }
            Self::Relay(_) => {
                // SVM origin has no on-chain approval; native tokens never need approval.
                if from.token.addr_type == 3 || from.token.native {
                    return Ok(None);
                }
                relay::relay_check_approval(
                    common.account_addr.as_str(),
                    chain_hash,
                    from,
                    to,
                    amount,
                    approve_title,
                    icon,
                )
                .await
            }
            Self::SunSwap(meta) => {
                sunswap::sunswap_check_approval(meta, from, to, amount, approve_title, icon).await
            }
            Self::CowSwap(meta) => {
                cowswap::cowswap_check_approval(meta, from, to, amount, approve_title, icon).await
            }
        }
    }

    #[frb(ignore)]
    pub async fn prepare_swap(
        &self,
        from: &ExchangeAsset,
        to: &ExchangeAsset,
        amount: &str,
        slippage_bps: u32,
    ) -> Result<PreparedSwap, String> {
        let common = self.common();
        match self {
            Self::Uniswap(_) | Self::PancakeSwap(_) => {
                if from.token.chain_hash != to.token.chain_hash {
                    return Err("cross-chain swap not supported".to_string());
                }
                let swapper =
                    AlloyAddress::from_str(&common.account_addr).map_err(|e| e.to_string())?;
                let cfg = self
                    .router_config()
                    .ok_or_else(|| "no engine".to_string())??;
                univ_router::prepare_router_swap(
                    &cfg,
                    swapper,
                    common.chain_hash,
                    from.token.addr.as_str(),
                    to.token.addr.as_str(),
                    amount,
                    slippage_bps,
                    from.token.native,
                )
                .await
            }
            Self::Relay(_) => relay::relay_prepare_swap(from, to, amount).await,
            Self::SunSwap(meta) => {
                sunswap::sunswap_prepare_swap(meta, from, to, amount, slippage_bps).await
            }
            Self::CowSwap(meta) => {
                cowswap::cowswap_prepare_swap(meta, from, to, amount, slippage_bps).await
            }
        }
    }

    #[frb(ignore)]
    pub async fn finalize_swap(
        &self,
        quote_blob: &str,
        permit_signature: Option<&str>,
        swap_title: String,
        swap_info: String,
        out_token: Option<BaseTokenInfo>,
    ) -> Result<TransactionRequestInfo, String> {
        let common = self.common();
        let chain_hash = common.chain_hash;
        let icon = common.icon_asset.clone();
        match self {
            Self::Uniswap(_) | Self::PancakeSwap(_) => {
                let swapper =
                    AlloyAddress::from_str(&common.account_addr).map_err(|e| e.to_string())?;
                univ_router::finalize_router_swap(
                    quote_blob,
                    swapper,
                    chain_hash,
                    permit_signature,
                    swap_title,
                    swap_info,
                    icon,
                    out_token,
                )
                .await
            }
            Self::Relay(_) => {
                relay::relay_finalize_swap(
                    quote_blob,
                    &common.account_addr,
                    chain_hash,
                    swap_title,
                    swap_info,
                    icon,
                    out_token,
                )
                .await
            }
            Self::SunSwap(meta) => {
                sunswap::sunswap_finalize_swap(
                    meta, quote_blob, swap_title, swap_info, icon, out_token,
                )
                .await
            }
            Self::CowSwap(meta) => {
                cowswap::cowswap_finalize_swap(
                    meta,
                    quote_blob,
                    permit_signature,
                    swap_title,
                    swap_info,
                    icon,
                    out_token,
                )
                .await
            }
        }
    }

    #[frb(ignore)]
    pub fn router_config(&self) -> Option<Result<RouterConfig, String>> {
        match self {
            Self::Uniswap(m) => Some(m.resolve()),
            Self::PancakeSwap(m) => Some(m.resolve()),
            Self::Relay(_) | Self::SunSwap(_) | Self::CowSwap(_) => None,
        }
    }

    /// Single source of truth for eager (load-time) validation. Returns the gate variant for
    /// providers that can validate all their tokens at load time, or `None` for lazy-only
    /// providers (validated by the 10s quote loop). Adding an eager provider = one arm here +
    /// one module gate fn; the orchestrator derives from this automatically.
    #[frb(ignore)]
    pub const fn eager_gate(&self) -> Option<EagerGate> {
        match self {
            Self::SunSwap(_) => Some(EagerGate::Sun),
            Self::Relay(_) => Some(EagerGate::Relay),
            Self::CowSwap(_) => Some(EagerGate::Cow),
            Self::Uniswap(_) | Self::PancakeSwap(_) => None,
        }
    }
}

/// Which eager (load-time) validation gate a provider supports. `None` (from
/// [`ExchangeProvider::eager_gate`]) = lazy-only, validated by the 10s quote loop.
/// Single source of truth: the orchestrator derives from
/// [`ExchangeProvider::eager_gate`], so adding a provider = one arm there + one module fn.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum EagerGate {
    Sun,
    Relay,
    Cow,
}

#[derive(Debug, Clone)]
pub struct ExchangeAsset {
    pub token: FTokenInfo,
    pub providers: Vec<ExchangeProvider>,
    pub halted: bool,
}

impl ExchangeAsset {
    #[frb(ignore)]
    pub fn relay_meta(&self) -> Option<&RelayMeta> {
        self.providers.iter().find_map(|provider| match provider {
            ExchangeProvider::Relay(meta) => Some(meta),
            ExchangeProvider::Uniswap(_)
            | ExchangeProvider::PancakeSwap(_)
            | ExchangeProvider::SunSwap(_)
            | ExchangeProvider::CowSwap(_) => None,
        })
    }
}

/// Who signs — wallet identity + credentials.
#[derive(Debug, Clone)]
pub struct SwapAuth {
    pub wallet_index: usize,
    pub account_index: usize,
    pub password: Option<String>,
    pub passphrase: Option<String>,
}

/// What to swap — provider carries chain context in `common()`.
#[derive(Debug, Clone)]
pub struct SwapParams {
    pub provider: ExchangeProvider,
    pub from: ExchangeAsset,
    pub to: ExchangeAsset,
    pub amount_in: String,
    pub slippage_bps: u32,
}

/// Display metadata composed on the Dart side and threaded into every tx built for a swap.
#[derive(Debug, Clone)]
pub struct ExchangeTxDisplay {
    pub swap_title: String,
    pub swap_info: String,
    pub approve_title: String,
    pub permit_title: String,
    pub out_token: Option<BaseTokenInfo>,
}
