# Security Policy

## Supported Versions

Tightlip follows semantic versioning. Security fixes are applied to the latest minor release line. Older release lines are not maintained.

## Reporting a Vulnerability

If you believe you have found a security issue in Tightlip, please **do not** open a public GitHub issue. Instead, email tightlip@heirloomlogic.com with:

- A description of the issue and its impact
- Steps to reproduce
- Any suggested remediation

You can expect an acknowledgement within a few business days. Once the issue is confirmed, we will coordinate a fix and a disclosure timeline with you.

## Threat Model

Tightlip is a build-time code generator. It reads a developer-authored config file (`Secrets.yml`), resolves environment-variable values from the developer's shell environment or CI environment, and emits a Swift source file that is compiled into the consuming target. It performs no network I/O and processes no untrusted input at runtime.

The obfuscated `static var` getters are a **defense against automated static scanners, `strings` extraction, single-hub bulk dumping, and cross-secret keystream crib-dragging** — **not encryption**. Each property decodes packed `UInt64` words using its own SplitMix64 keystream and word transform with no `Foundation` base64 stubs, no `"Tightlip"` / `fatalError` beacon strings, no shared salt table, and no permanent global `static let` cache.

Even so, **client-side obfuscation cannot defeat a targeted AI-assisted decompiler or runtime analysis**. Tool-connected LLM agents driving Ghidra, IDA Pro, Binary Ninja, or Swift-aware decompilers (and dynamic hooks like Frida or HTTPS MITM proxies) can trace backward from SDK call sites or network headers and recover any constant reconstructed inside a shipped binary, without manual reverse engineering. **Never put high-value or privileged credentials in a client binary** (LLM provider keys, Stripe/AWS secret keys, HMAC request-signing keys, private keys, database credentials). Put privileged operations behind a backend proxy or use Apple App Attest (`DCAppAttestService`).

In addition, shipping an `access: public` secrets target as a dynamic `.framework`/`.dylib` exports every property getter by name in the Mach-O symbol table, bypassing obfuscation. Always link the secrets target statically and strip symbols in Release builds.

Two properties of the design deserve explicit attention when reviewing changes to a project that uses Tightlip:

- **`Secrets.yml` chooses which environment variables get embedded in the build product.** A pull request that edits `Secrets.yml` to map a property onto a CI credential (say, `key: AWS_SECRET_ACCESS_KEY`) exfiltrates that credential through the built artifact itself — no code execution or network access required. Review `Secrets.yml` diffs with the same care as code, and build untrusted pull requests with a minimal environment.
- **The `envFile:` directive names a file that is executed (shell-sourced) at build time.** Inside SwiftPM's plugin sandbox this is no more power than any build-tool plugin already has, but builds run with `--disable-sandbox` (a common workaround on some CI images) turn a repository-controlled `envFile: ./x.sh` into unsandboxed shell execution. Don't disable the sandbox when building repositories you don't trust.

- **Project-local files can ship inside the app.** Xcode's synchronized folders copy every non-source file in a target's folder into the built bundle, which would include `Secrets.yml` (env-var names) and a project-local env file (plaintext values). The plugin fails the build when the env file is a bundle resource and warns for `Secrets.yml`; clear their Target Membership.
- **The build directory holds secrets.** Both the generated `Tightlip.swift` (reversible obfuscated form) and the plugin's `forwarded-environment` file (plaintext forwarded variables) are written with `0600` permissions in the plugin work directory. When `TIGHTLIP_ENV` is set and matches a section, `forwarded-environment` includes only that section's variables; otherwise it includes every section's variables because the plugin cannot know which section `CONFIGURATION` selects. Treat DerivedData, `.build`, and any CI cache of them as secret-bearing.

Plausible in-scope security issues:

- Path traversal or arbitrary file read via `envFile:` directive
- Command injection in the zsh subprocess that sources `~/.zshenv`
- Sensitive values appearing in build logs, error output, or temporary files
- Race conditions in the build-tool plugin work directory

Out of scope:

- "An attacker or AI decompiler with the binary can recover secrets compiled into the app" — yes; see above. Never ship privileged backend secrets in a client binary.
- Secrets present in `~/.zshenv` or other developer-machine env-var sources being read by the plugin — that is the design.
- Upstream Persnicket or swift-format issues — report those to their respective projects.

Reports on cosmetic issues or DocC content should be filed as regular GitHub issues.
