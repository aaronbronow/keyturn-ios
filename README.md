# Keyturn iOS (`keyturn-ios`)

Native iOS companion application (`com.packablock.keyturn`) for **Keyturn** built with **SwiftUI** and **Secure Enclave**.

## Core Functions

1. **OTP & Policy-Gate Authenticator:** Offline RFC 6238 TOTP & rotating Keyturn codes integrated with `aicomputer` (`secrets-broker-mcp`) and future `packablock` policy gates.
2. **Mobile `yamlchain` Sync & Allow/Deny Surface:** Syncs a local verified `yaml-chain` (`1.0.0`) replica with `aicomputer` or `packablock` ledgers, receives blind **Time Sensitive** APNs wake-up pushes (tap-to-open-app, no lock-screen breakout), and writes biometric-signed **Allow / Deny** decisions back to the chain.

## Apple App ID (`com.packablock.keyturn`) Capabilities

- Push Notifications (`aps-environment`)
- Time Sensitive Notifications (`com.apple.developer.usernotifications.time-sensitive`)
- Associated Domains (`com.apple.developer.associated-domains`)
- App Groups (`group.com.packablock.keyturn`)
- Data Protection (`NSFileProtectionCompleteUntilFirstUserAuthentication`)

## Workspace Contract (`Makefile`)

```bash
make help    # Show available targets
make check   # Run Swift/Xcode unit tests (once Xcode project is initialized)
```
