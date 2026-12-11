# Obfuscation and Threat Model

What Tightlip's per-secret obfuscation protects against, why AI-assisted decompilers still defeat any client-embedded secret, and what to use instead for high-value credentials.

## Overview

The generated `Secrets` enum emits each value as an `@inline(__always)` computed `static var` getter that reconstructs UTF-8 bytes from packed `UInt64` words using its own SplitMix64 keystream and word transform:

```swift
nonisolated enum Secrets {
    @inline(__always)
    static var appAPIKey: Swift.String {
        /* per-secret Hasher barrier + SplitMix64 keystream + word unmasking */
    }
}
```

Call sites see plain `String` (`Secrets.appAPIKey`). Every standard-library symbol is qualified with `Swift.` (`Swift.String`, `Swift.UInt64`, `Swift.Hasher`, `Swift.UTF8`), with no `Foundation` import, no `fatalError` strings, no shared salt table, and no centralized `decode(_:)` function.

## What Obfuscation Buys You

- **`strings` and scanner resistance.** Running `strings`, regex key-hunters, or Base64 entropy scanners on the shipped binary will not surface your secrets or self-identifying `"Tightlip"` / `fatalError` / `Tightlip.swift` beacon strings in `__TEXT,__cstring`.
- **No single decoder hub.** Each property carries its own parameters, word transform variant, and inline reconstruction loop rather than funneling every secret in the app through one shared `decode(_:)` function and one contiguous salt array in `__DATA_CONST,__const`.
- **No keystream reuse across or within secrets.** Each property derives an independent 64-bit keystream for its full byte length from a domain-separated SHA-256 expansion of the build-time master seed and property name. Knowing one secret (such as a base URL) reveals nothing about any other secret in the enum.
- **No permanent global plaintext table.** Computed `static var` properties construct the `String` on demand instead of pinning every accessed secret in adjacent `__DATA,__common` globals for the lifetime of the process. (Once returned to app code or an SDK, however, Tightlip cannot control how long the caller retains that `String`.)

## What It Doesn't Buy You (AI-Assisted Decompiling)

**No client-side obfuscation can stop a targeted AI decompiler.** Tool-connected LLM agents driving Ghidra, IDA Pro, Binary Ninja, or Swift-aware decompilers (as well as dynamic instrumentation like Frida or an HTTPS proxy) can find an SDK initialization call (`RevenueCat.configure`, `URLRequest` headers, etc.), trace its argument backward in the decompiled CFG, and emulate or execute the local word arithmetic statically — without needing manual reverse-engineering expertise or a debugger.

> "The obfuscated `static var` getters are a **defense against automated static scanners, `strings` extraction, single-hub bulk dumping, and cross-secret keystream crib-dragging** — **not encryption**. **Never put high-value or privileged credentials in a client binary.**" — `SECURITY.md`

To help catch accidental backend-credential leaks early, both builds and `swift package tightlip-check` emit a `warning:` (without printing any secret value) if a resolved value matches an unambiguous server-only credential format (`sk_live_` / `rk_live_`, `sk-ant-`, `sk-proj-`, `AKIA…`, `ghp_` / `github_pat_`, `xoxb-`, `sb_secret_`, PEM private keys, or GCP service-account JSON).

### What Belongs in Tightlip vs. What Never Should

| Credential type | Safe in Tightlip? | Why / Architectural alternative |
|---|---|---|
| Public or client-scoped SDK keys (RevenueCat public key, Sentry DSN, PostHog/TelemetryDeck app ID, public Firebase config) | **Yes** | Designed to ship in mobile apps; Tightlip keeps them out of git and strips trivial static scanners. |
| App environment / feature URLs (`staging` vs. `production` endpoints) | **Yes** | Not secrets, though Tightlip keeps them clean per build environment. |
| Request signing / app-authenticity keys (static HMAC signing keys) | **No** | An AI agent extracts static signing keys and forges signatures offline forever. Use **Apple App Attest (`DCAppAttestService`) / DeviceCheck** backed by the Secure Enclave. |
| Paid or privileged API keys (OpenAI, Anthropic, Stripe `sk_live_`, AWS `AKIA`, GitHub PATs, Supabase `service_role`) | **No** | Compromised keys let attackers bill your account or read all user data. Put them behind a **Backend-for-Frontend (BFF) / Edge Proxy** (Cloudflare Workers, Cloud Run, etc.). |
| Private keys / asymmetric signing certificates / DB passwords | **No** | Mint **short-lived, narrowly scoped tokens** after user auth or keep keys strictly server-side; store device-local keys in the **Keychain / Secure Enclave**. |

## Release Build Hardening

Obfuscated machine code still benefits from stripping symbols and metadata in Release builds:

- **Link `Secrets` modules statically.** Never ship an `access: public` secrets target as a standalone dynamic `.framework` or `.dylib`, which exports every property getter by name in the Mach-O symbol table (see <doc:SharingAcrossModules>).
- **Xcode Release build settings** on the final app target:
  - `DEAD_CODE_STRIPPING = YES`
  - `STRIP_INSTALLED_PRODUCT = YES`
  - `STRIP_STYLE = all` (on the main executable)
  - `SWIFT_REFLECTION_METADATA_LEVEL = none` (when your app does not rely on `Mirror` reflection)
- **SwiftPM macOS / CLI executables:** `swift build -c release` leaves symbols intact by default; run `strip` on the built executable before distribution.

The build directory also holds secrets during compilation: `Tightlip.swift` (`0600`) contains reversible obfuscated code, and `forwarded-environment` (`0600`) holds plaintext environment variables forwarded by the plugin (scoped to `TIGHTLIP_ENV` when set, or all sections otherwise). Treat `.build`, `DerivedData`, and any CI cache of either as secret-bearing.

The full threat model — including in-scope and out-of-scope security issues — lives in [`SECURITY.md`](https://github.com/heirloomlogic/Tightlip/blob/main/SECURITY.md).

## Why Determinism Matters

The build-time master seed is derived deterministically from the sorted name/value pairs and never emitted into generated code. Identical inputs produce byte-identical generated files. Without this, every build would write a different file and force a downstream recompile even when no secret changed. The tool also skips the write when the file on disk already matches, keeping its modification timestamp intact.

## See Also

- <doc:SharingAcrossModules>
- <doc:EnvironmentSourcing>
