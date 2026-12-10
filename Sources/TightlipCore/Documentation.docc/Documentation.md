# ``TightlipCore``

A SwiftPM build-tool plugin that generates a typed Swift `Secrets` enum from environment variables at build time.

@Metadata {
    @DisplayName("Tightlip")
    @TitleHeading("Framework")
}

## Overview

![Tightlip logo](Tightlip-logo)

Tightlip reads a `Secrets.yml` config at the consuming target's source root, resolves each declared environment variable from the developer's shell or CI environment, and emits a Swift source file containing a `Secrets` enum. Stored values are obfuscated per secret from deterministic build-time parameters so identical inputs produce byte-identical generated files. Plaintext secrets never enter source control.

## Topics

### Essentials

- <doc:GettingStarted>

### Tooling

- <doc:CheckingConfig>

### How-To Guides

- <doc:SectionedConfigs>
- <doc:EnvFileDirective>
- <doc:SharingAcrossModules>
- <doc:ContinuousIntegration>
- <doc:Troubleshooting>

### Reference

- <doc:ConfigGrammar>
- <doc:EnvironmentSelection>

### Explanation

- <doc:Obfuscation>
- <doc:EnvironmentSourcing>

### Parsing

- ``ParsedSecret``
- ``ParsedSection``
- ``ParsedConfig``
- ``ParsedConfigFile``
- ``AccessLevel``

### Diagnostics

- ``suspiciousSecretLabel(for:)``
