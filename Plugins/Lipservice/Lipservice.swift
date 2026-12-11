import Foundation
import PackagePlugin

@main
struct Lipservice: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        guard let sourceTarget = target as? SourceModuleTarget else { return [] }
        let tool = try context.tool(named: "LipserviceTool")
        return [
            makeCommand(
                executable: tool.url,
                configURL: sourceTarget.directoryURL.appending(path: "Secrets.yml"),
                workDirectory: context.pluginWorkDirectoryURL,
                displayName: target.name,
                resources: resourcePaths(sourceTarget.sourceFiles),
                removalHint: "Drop it from the target's `resources:` and list it under `exclude:`"
            )
        ]
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

extension Lipservice: XcodeBuildToolPlugin {
    func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
        let tool = try context.tool(named: "LipserviceTool")
        let configURL = context.xcodeProject.directoryURL
            .appending(path: target.displayName)
            .appending(path: "Secrets.yml")
        return [
            makeCommand(
                executable: tool.url,
                configURL: configURL,
                workDirectory: context.pluginWorkDirectoryURL,
                displayName: target.displayName,
                resources: resourcePaths(target.inputFiles),
                removalHint: "Remove it from the target (File inspector → Target Membership)"
            )
        ]
    }
}
#endif

private func makeCommand(
    executable: URL,
    configURL: URL,
    workDirectory: URL,
    displayName: String,
    resources: [String],
    removalHint: String
) -> Command {
    let outputURL = workDirectory.appending(path: "Tightlip.swift")
    var arguments = [configURL.path(percentEncoded: false), outputURL.path(percentEncoded: false)]
    var inputFiles: [URL] = []

    // A declared input that doesn't exist fails package builds before the tool runs,
    // with a build-system error that never mentions Tightlip. Leaving it out lets the
    // tool's own "config missing" error through; the plugin runs at every build plan,
    // so tracking starts with the first build after the file appears.
    if isRegularFile(configURL) {
        inputFiles.append(configURL)
    }
    if isBundled(configURL, resources: resources) {
        Diagnostics.warning(
            "Secrets.yml is copied into the \(displayName) bundle as a resource, exposing the "
                + "environment variable names it declares. \(removalHint); the plugin reads it from disk.",
            file: configURL.path(percentEncoded: false)
        )
    }
    if let configText = try? String(contentsOf: configURL, encoding: .utf8) {
        let configLines = configText.components(separatedBy: "\n")
        if let envFile = envFileInput(configLines: configLines, configURL: configURL) {
            inputFiles.append(envFile)
            if isBundled(envFile, resources: resources) {
                Diagnostics.error(
                    "\(envFile.lastPathComponent) is copied into the \(displayName) bundle as a resource, "
                        + "which would ship its plaintext secrets. \(removalHint), "
                        + "or move it outside the target's folder.",
                    file: envFile.path(percentEncoded: false)
                )
            }
        }
        let forwardedURL = workDirectory.appending(path: "forwarded-environment")
        if writeForwardedEnvironment(configLines: configLines, to: forwardedURL) {
            arguments.append(forwardedURL.path(percentEncoded: false))
            inputFiles.append(forwardedURL)
        }
    }

    return .buildCommand(
        displayName: "Lipservice (\(displayName))",
        executable: executable,
        arguments: arguments,
        inputFiles: inputFiles,
        outputFiles: [outputURL]
    )
}

/// Locates the env file the tool will source, so edits to it re-trigger generation.
///
/// This mirrors TightlipCore's header recognition (`extractHeaderDirectives`) and path
/// resolution (`resolveEnvFilePath`) just closely enough for input tracking: `envFile:`
/// may sit anywhere in the run of directive lines that opens the file, before or after
/// `access:`.
/// Plugins can't depend on library targets, so the duplication is deliberate and
/// fail-open: if this scan ever disagrees with the real parser, the worst case is
/// input tracking as stale as it was before this existed — the tool remains the sole
/// source of truth for build output.
private func envFileInput(configLines: [String], configURL: URL) -> URL? {
    var declared: String?
    for rawLine in configLines {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        let stripped = line.trimmingCharacters(in: .whitespaces)
        if stripped.isEmpty || stripped.hasPrefix("#") { continue }
        guard isDirective(line) else { break }
        if stripped.hasPrefix("envFile:") {
            declared = String(stripped.dropFirst("envFile:".count))
                .trimmingCharacters(in: .whitespaces)
        }
    }

    let home = FileManager.default.homeDirectoryForCurrentUser
    let resolved: URL
    switch declared {
    case nil:
        resolved = home.appending(path: ".zshenv")
    case let path? where path.hasPrefix("~/"):
        resolved = home.appending(path: String(path.dropFirst(2)))
    case let path? where path.hasPrefix("/"):
        resolved = URL(fileURLWithPath: path)
    case let path?:
        resolved = configURL.deletingLastPathComponent().appending(path: path)
    }

    // Declaring a nonexistent input file makes the build error rather than skip, and a
    // directory would re-trigger generation whenever any entry in it changes. This runs
    // at every build plan, so tracking self-heals on the first build after the file
    // appears.
    let standardized = resolved.standardizedFileURL
    return isRegularFile(standardized) ? standardized : nil
}

/// Copies the environment variables the config names (plus `TIGHTLIP_ENV`) from the
/// plugin's own environment into a build input the tool reads.
///
/// Two build-system behaviors make this necessary. SwiftPM's `swiftbuild` backend runs
/// build commands in a synthesized environment, so without it a variable exported by
/// the caller (a CI job's `env:` block) never reaches the tool. And variables aren't
/// files the build system can watch, so without it changing `TIGHTLIP_ENV` or a secret's
/// value leaves the previous output in place. The file is rewritten only when its
/// contents change — a changed value re-runs the tool; an unchanged one doesn't.
///
/// Values travel through a 0600 file rather than `Command`'s `environment:`, which
/// `xcodebuild` echoes into build logs. When `TIGHTLIP_ENV` is set and matches a section,
/// only that section's variables are written; otherwise every section's variables are
/// included because the plugin cannot know which section `CONFIGURATION` will select —
/// making this the most sensitive file in the build directory.
///
/// Returns whether the file is in place. On any failure, the tool falls back to its own
/// environment — exactly the behavior before forwarding existed.
private func writeForwardedEnvironment(configLines: [String], to url: URL) -> Bool {
    let environment = ProcessInfo.processInfo.environment
    var entries = Data()
    for name in forwardedNames(configLines: configLines, environment: environment).sorted() {
        guard let value = environment[name] else { continue }
        entries.append(Data("\(name)=\(value)".utf8))
        entries.append(0)
    }

    let path = url.path(percentEncoded: false)
    var status = stat()
    if lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_mode & 0o077 == 0,
        FileManager.default.contents(atPath: path) == entries
    {
        return true
    }
    try? FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    // Created 0600 from the first byte (FileManager.createFile applies permissions only
    // after writing), exclusively and without following a planted symlink, then renamed
    // over the destination.
    let temporary = url.deletingLastPathComponent()
        .appending(path: ".\(url.lastPathComponent).\(UUID().uuidString)")
        .path(percentEncoded: false)
    let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { return false }
    let wroteAll: Bool = entries.withUnsafeBytes { buffer in
        guard let baseAddress = buffer.baseAddress, !buffer.isEmpty else { return true }
        var totalWritten = 0
        while totalWritten < buffer.count {
            let n = write(fd, baseAddress.advanced(by: totalWritten), buffer.count - totalWritten)
            if n > 0 {
                totalWritten += n
            } else if n < 0, errno == EINTR {
                continue
            } else {
                return false
            }
        }
        return true
    }
    let closed = close(fd) == 0
    guard wroteAll, closed, rename(temporary, path) == 0 else {
        unlink(temporary)
        return false
    }
    return true
}

/// Every identifier on the right of a `name: VALUE` or `name: VALUE?` line, plus
/// `TIGHTLIP_ENV`. When `TIGHTLIP_ENV` is set and matches a section in a sectioned config,
/// only that section's identifiers are forwarded so another section's secrets (such as
/// production keys during a staging build) stay out of `forwarded-environment`. Otherwise
/// all sections are forwarded, failing open when the config is flat or malformed.
///
/// Directive lines are skipped, so `access: public` doesn't forward a variable named
/// `public`. Deliberately looser than the real grammar (`splitMapping` in TightlipCore):
/// an extra name only costs an unused entry, and the tool rejects malformed configs anyway.
private func forwardedNames(configLines: [String], environment: [String: String]) -> Set<String> {
    var allNames: Set<String> = ["TIGHTLIP_ENV"]
    var sections: [String: Set<String>] = [:]
    var currentSection: String?
    var inHeader = true
    var isSectioned: Bool?

    for rawLine in configLines {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        let stripped = line.trimmingCharacters(in: .whitespaces)
        if stripped.isEmpty || stripped.hasPrefix("#") { continue }
        if inHeader, isDirective(line) { continue }
        inHeader = false

        if isSectioned == nil {
            isSectioned = isSectionHeaderLine(line, stripped: stripped)
        }

        if isSectioned == true, isSectionHeaderLine(line, stripped: stripped) {
            let sectionName = String(stripped.dropLast())
            currentSection = sectionName
            if sections[sectionName] == nil {
                sections[sectionName] = []
            }
            continue
        }

        guard let colon = stripped.firstIndex(of: ":") else { continue }
        var value = stripped[stripped.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if value.hasSuffix("?") {
            value.removeLast()
        }
        if isIdentifier(value) {
            allNames.insert(value)
            if isSectioned == true, let currentSection {
                sections[currentSection, default: []].insert(value)
            }
        }
    }

    if isSectioned == true,
        let explicit = environment["TIGHTLIP_ENV"],
        !explicit.isEmpty,
        let scoped = sections[explicit]
    {
        return scoped.union(["TIGHTLIP_ENV"])
    }
    return allNames
}

private func isSectionHeaderLine(_ rawLine: String, stripped: String) -> Bool {
    guard let first = rawLine.first, !first.isWhitespace, stripped.hasSuffix(":") else { return false }
    let name = String(stripped.dropLast())
    return isIdentifier(name) && !stripped.contains(" ")
}

/// Whether `line` is an `envFile:` or `access:` directive at column 1. Both names are
/// reserved as secret names, so a line like this is never a mapping.
private func isDirective(_ line: String) -> Bool {
    line.hasPrefix("envFile:") || line.hasPrefix("access:")
}

private func isIdentifier(_ s: String) -> Bool {
    guard let first = s.first, first.isASCII, first.isLetter || first == "_" else { return false }
    return s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
}

/// Files the target copies into its product as resources. Xcode's synchronized folders
/// (the default for new targets) do this to every non-source file in the folder —
/// including `Secrets.yml` and a project-local env file. Both standardized and
/// symlink-resolved paths are recorded so symlinks in either direction still match.
private func resourcePaths(_ files: FileList) -> [String] {
    var seen: Set<String> = []
    var paths: [String] = []
    for file in files where file.type == .resource {
        for candidate in [file.url.standardizedFileURL, file.url.resolvingSymlinksInPath().standardizedFileURL] {
            let path = candidate.path(percentEncoded: false)
            if seen.insert(path).inserted {
                paths.append(path)
            }
        }
    }
    return paths
}

/// Whether `file` is a resource itself or sits inside a directory resource (a SwiftPM
/// `.copy("Config")`, an Xcode folder reference), checking both its lexical path and its
/// symlink-resolved target path.
private func isBundled(_ file: URL, resources: [String]) -> Bool {
    let candidates = [
        file.standardizedFileURL.path(percentEncoded: false),
        file.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false),
    ]
    return candidates.contains { path in
        resources.contains { resourcePath in
            path == resourcePath
                || path.hasPrefix(resourcePath.hasSuffix("/") ? resourcePath : resourcePath + "/")
        }
    }
}

private func isRegularFile(_ url: URL) -> Bool {
    var isDirectory: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
    return exists && !isDirectory.boolValue
}
