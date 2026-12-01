use crate::{models::keypair::KeyPairInfo, utils::helpers::decode_secret_key};
use zilpay::background::bg_crypto::CryptoOperations;
pub use zilpay::background::Background;
use zilpay::proto::keypair::KeyPair;
use zilpay::secrecy::{ExposeSecret, SecretString};

pub fn gen_bip39_words(count: u8) -> Result<String, String> {
    Background::gen_bip39(count)
        .map(|secret_words| secret_words.expose_secret().to_string())
        .map_err(|e| e.to_string())
}

pub fn gen_polyseed_words() -> Result<String, String> {
    Ok(zilpay::crypto::monero_seed_utils::gen_polyseed_phrase()
        .expose_secret()
        .to_string())
}

pub fn gen_monero_legacy_words() -> Result<String, String> {
    Ok(zilpay::crypto::monero_seed_utils::gen_monero_legacy_phrase()
        .expose_secret()
        .to_string())
}

pub fn get_monero_legacy_wordlist() -> Vec<String> {
    zilpay::crypto::monero_seed_utils::monero_legacy_english_wordlist()
}

pub fn check_not_exists_bip39_words(words: Vec<String>, _lang: String) -> Vec<usize> {
    // TODO: add more lang for bip39.
    let words = words
        .into_iter()
        .map(|w| SecretString::new(w.into()))
        .collect::<Vec<SecretString>>();
    Background::find_invalid_bip39_words(&words)
}

pub fn gen_keypair() -> Result<KeyPairInfo, String> {
    let (sk, pk) = Background::gen_keypair().map_err(|e| e.to_string())?;

    Ok(KeyPairInfo { sk, pk })
}

pub fn keypair_from_sk(sk: String) -> Result<KeyPairInfo, String> {
    let sk = decode_secret_key(&sk)?;
    let (pk, sk) = KeyPair::from_sk_bytes(sk).map_err(|e| e.to_string())?;

    Ok(KeyPairInfo {
        sk: zilpay::alloy::hex::encode(sk),
        pk: zilpay::alloy::hex::encode(pk),
    })
}

pub fn init_app() {
    // Default utilities - feel free to customize
    flutter_rust_bridge::setup_default_user_utils();
}
