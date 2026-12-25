# Surca Journeys

An iPhone app to plan each day of a trip, record it and relive it later: places, routes, notes, photos and, if you want, your GPS track. No account, no servers: your trips stay on your iPhone.

*Surcar* is Spanish for traveling across the sea or the sky. It comes from *surco*, the mark left behind.

In development: version 1.0 is being tested before the App Store. [Privacy policy](PRIVACY.md).

## How it is built

- **Rust** for the data and the logic: `core/` stores everything in small binary files, with no runtime dependencies; `ffi/` is what the app sees.
- **SwiftUI**, **MapKit** and **PhotoKit** for the app (`ios/`).
- **GitHub Actions** builds it on macOS, only by hand (`.github/workflows/ios.yml`).
- **[UniFFI](https://github.com/mozilla/uniffi-rs)** generates the Swift side of the Rust code.

## Commands

```
cargo test
cargo build --release
cargo bench -p surca-core
```

## License

[MIT](LICENSE)
