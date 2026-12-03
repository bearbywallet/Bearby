# Bearby Mobile Wallet

Bearby is a quantum-resistant, multi-currency decentralized wallet. Create and interact with decentralized applications across multiple blockchains with industry-leading security powered by advanced cryptographic primitives.

<p align="center">
  <a href="https://zilpay.io"><img src="https://github.com/zilpay/zilpay-mobile/blob/master/imgs/preview.png"></a>
</p>

## Features

- **Multi-Currency Support**: Manage multiple cryptocurrencies in one secure wallet
- **Quantum-Resistant Security**: Implemented with post-quantum cryptographic algorithms
- **Native Performance**: Core functionality written in Rust for optimal speed and security
- **Modern UI/UX**: Built with Flutter for a smooth, responsive experience across platforms
- **Decentralized App Browser**: Interact with dApps directly through the wallet interface
- **Open Source**: Fully transparent codebase

## Cryptographic Foundations

Bearby employs a comprehensive set of cryptographic primitives to ensure maximum security:

- **NTRU Prime**: Post-quantum cryptography for future-proof security
- **Cyber**: Advanced cryptographic library for blockchain operations
- **AES**: Industry-standard symmetric encryption
- **Kuznechik**: GOST R 34.12-2015 encryption algorithm
- **Argon2**: Secure key derivation and password hashing

## Technology Stack

- **Frontend**: Flutter/Dart
- **Core Logic**: Rust
- **Blockchain Integration**: Native rust implementations

## Getting Started

Clone the repository:
```bash
$ git clone https://github.com/bearbywallet/Bearby.git
$ cd Bearby
```

### Prerequisites
- Flutter SDK
- Rust toolchain
- Android SDK or Xcode (for iOS)

### Install Dependencies

```bash
$ flutter pub get
$ cargo build
```

### Run Development Build

```bash
# Run on iOS simulator
$ flutter run -d ios

# Run on Android emulator
$ flutter run -d android

# Run on connected device
$ flutter run -d device
```

### Testing

#### Running Integration Tests

Integration tests ensure that your app works correctly end-to-end, including Rust and Flutter components:

```bash
# Run with specific test
$ flutter drive --driver=test_driver/integration_test.dart --target=integration_test/main.dart

# Run all tests in integration_test directory
$ flutter drive --driver=test_driver/integration_test.dart --target=integration_test
```

Make sure your Rust library is compiled before running the tests:

```bash
$ cd rust
$ cargo build --release
```

#### Unit Tests

For running Flutter unit tests:

```bash
$ flutter test
```

For running Rust unit tests:

```bash
$ cd rust
$ cargo test
```

### Build Release Version

```bash
# iOS
$ flutter build ios --release

# Android
$ flutter build appbundle
```

### Linux AppImage

The AppImage build bundles Flutter, the Rust library, GTK and the app's shared
library dependencies into a single executable file.

Prerequisites (Ubuntu/Debian):

```bash
$ sudo apt install build-essential cmake ninja-build pkg-config curl \
    libgtk-3-dev libwebkit2gtk-4.1-dev squashfs-tools
```

Build:

```bash
$ ./scripts/build-appimage.sh
```

The result is written to `dist/`:

```text
dist/Bearby-<version>-x86_64.AppImage
dist/Bearby-<version>-x86_64.AppImage.sha256
```

The script downloads pinned `linuxdeploy`/AppImage tooling into
`~/.cache/bearby-appimage-tools` on first use. Set `BEARBY_SMOKE_TEST=1` to
launch the finished AppImage for 15 seconds as a startup check. Set
`SKIP_FLUTTER_BUILD=1` to repackage an existing Flutter release bundle.

On distributions that do not ship FUSE 2 by default (for example Ubuntu 22.04
and newer), install `libfuse2` to run the AppImage normally. As a fallback it
can be started without FUSE:

```bash
$ ./Bearby-<version>-x86_64.AppImage --appimage-extract-and-run
```

> The dApp browser uses WebKitGTK. If the target system does not provide the
> WebKit helper processes (`libwebkit2gtk-4.1-0` on Debian/Ubuntu), the wallet
> itself still runs, but the in-app browser will not start.

## Author

* **Rinat** - *Initial work* - [hicaru](https://github.com/hicaru)
