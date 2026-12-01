pub use zilpay::proto::keypair::KeyPair;

pub struct KeyPairInfo {
    pub sk: String,
    pub pk: String,
}

impl From<KeyPair> for KeyPairInfo {
    fn from(value: KeyPair) -> Self {
        match value {
            KeyPair::Secp256k1Sha256((pk, sk)) => Self {
                sk: zilpay::alloy::hex::encode(sk),
                pk: zilpay::alloy::hex::encode(pk),
            },
            KeyPair::Secp256k1Keccak256((pk, sk)) => Self {
                sk: zilpay::alloy::hex::encode(sk),
                pk: zilpay::alloy::hex::encode(pk),
            },
            KeyPair::Secp256k1Bitcoin((pk, sk, _, _)) => Self {
                sk: zilpay::alloy::hex::encode(sk),
                pk: zilpay::alloy::hex::encode(pk),
            },
            KeyPair::Secp256k1Tron((pk, sk)) => Self {
                sk: zilpay::alloy::hex::encode(sk),
                pk: zilpay::alloy::hex::encode(pk),
            },
            KeyPair::Ed25519Solana((pk, sk)) => Self {
                sk: zilpay::alloy::hex::encode(sk),
                pk: zilpay::alloy::hex::encode(pk),
            },
            KeyPair::Ed25519Monero((pub_s, pub_v, priv_s, priv_v, _)) => Self {
                sk: format!(
                    "{}{}",
                    zilpay::alloy::hex::encode(priv_s),
                    zilpay::alloy::hex::encode(priv_v)
                ),
                pk: format!(
                    "{}{}",
                    zilpay::alloy::hex::encode(pub_s),
                    zilpay::alloy::hex::encode(pub_v)
                ),
            },
        }
    }
}
