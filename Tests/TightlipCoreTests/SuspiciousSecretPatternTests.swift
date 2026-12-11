import Testing
import TightlipCore

@Suite("suspiciousSecretLabel")
struct SuspiciousSecretPatternTests {
    private static func fake(_ parts: String..., repeating char: Character = "0", count: Int = 24) -> String {
        parts.joined() + String(repeating: char, count: count)
    }

    private static let serverOnlyCases: [(value: String, expectedLabel: String)] = [
        (fake("sk", "_", "live_", count: 24), "Stripe secret key"),
        (fake("rk", "_", "live_", repeating: "A", count: 24), "Stripe secret key"),
        (fake("sk", "-", "ant-", repeating: "x", count: 20), "Anthropic API key"),
        (fake("sk", "-", "proj-", repeating: "x", count: 20), "OpenAI API key"),
        (fake("sk", "-", "svcacct-", repeating: "x", count: 20), "OpenAI API key"),
        (fake("sk", "-", "admin-", repeating: "x", count: 20), "OpenAI API key"),
        (["AKIA", "IOSFODNN7EXAMPLE"].joined(), "AWS access key ID"),
        (fake("ghp", "_", repeating: "1", count: 20), "GitHub access token"),
        (fake("gho", "_", repeating: "1", count: 20), "GitHub access token"),
        (fake("ghu", "_", repeating: "1", count: 20), "GitHub access token"),
        (fake("ghs", "_", repeating: "1", count: 20), "GitHub access token"),
        (fake("ghr", "_", repeating: "1", count: 20), "GitHub access token"),
        (fake("github", "_pat_", repeating: "1", count: 20), "GitHub access token"),
        (fake("xox", "b-", repeating: "9", count: 20), "Slack API token"),
        (fake("xox", "p-", repeating: "9", count: 20), "Slack API token"),
        (fake("xapp", "-", repeating: "9", count: 20), "Slack API token"),
        (fake("sb", "_secret_", repeating: "a", count: 20), "Supabase secret key"),
        (["-----BEGIN ", "PRIVATE KEY-----\nfake-body\n-----END ", "PRIVATE KEY-----"].joined(), "PEM private key"),
        (
            ["-----BEGIN RSA ", "PRIVATE KEY-----\nfake-body\n-----END RSA ", "PRIVATE KEY-----"].joined(),
            "PEM private key"
        ),
        (
            #"{"type":"service_account","project_id":"demo","private_key":"fake"}"#,
            "Google Cloud service-account JSON"
        ),
    ]

    private static let safeCases: [String] = [
        "",
        "dummy-value-for-tests",
        "https://api.example.com/v1",
        fake("pk", "_", "live_", count: 24),
        fake("sk", "_", "test_", count: 24),
        fake("appl", "_", repeating: "a", count: 24),
        fake("goog", "_", repeating: "a", count: 24),
        "AIzaSyDummyPublicClientFirebaseKey12345",
        fake("phc", "_", repeating: "p", count: 24),
        fake("sb", "_publishable_", repeating: "p", count: 24),
        "-----BEGIN PUBLIC KEY-----\nfake-body\n-----END PUBLIC KEY-----",
        "sk_live_short",
        "sk-ant-short",
        "AKIA123",
        "AKIAIOSFODNN7EXAMPL!",
        "AKIAAAAAAAAAAAAAAAAÄ",
        #"{"type":"authorized_user","client_id":"abc"}"#,
    ]

    @Test(arguments: serverOnlyCases)
    func flagsUnambiguousServerOnlySecrets(item: (value: String, expectedLabel: String)) {
        #expect(suspiciousSecretLabel(for: item.value) == item.expectedLabel)
    }

    @Test(arguments: safeCases)
    func ignoresClientSafeAndAmbiguousValues(value: String) {
        #expect(suspiciousSecretLabel(for: value) == nil)
    }

    @Test func buildAndCheckWarnWithoutFailingOrLeakingValue() throws {
        let prefix = ["sk", "live", ""].joined(separator: "_")
        let syntheticSecret = "\(prefix)TESTFAKE0000111122223333"
        let run = try ScratchTarget(config: "billingKey: ACME_BILLING_KEY")
        let env = ["ACME_BILLING_KEY": syntheticSecret]

        let build = run.generate(processEnvironment: env)
        #expect(build.succeeded, "warning must not fail build: \(build.lines)")
        #expect(build.errors.isEmpty)
        let buildWarnings = build.lines.filter { $0.hasPrefix("warning: ACME_BILLING_KEY (Secrets.billingKey)") }
        #expect(buildWarnings.count == 1, "lines: \(build.lines)")
        #expect(buildWarnings[0].contains("Stripe secret key"))
        for line in build.lines {
            #expect(!line.contains(syntheticSecret), "leaked secret in build line: \(line)")
            #expect(!line.contains(prefix), "leaked prefix in build line: \(line)")
            #expect(!line.contains("TESTFAKE0000"), "leaked body in build line: \(line)")
        }

        let check = run.check(processEnvironment: env)
        #expect(check.succeeded)
        let checkWarnings = check.lines.filter { $0.hasPrefix("warning: ACME_BILLING_KEY (Secrets.billingKey)") }
        #expect(checkWarnings.count == 1, "lines: \(check.lines)")
        for line in check.lines {
            #expect(!line.contains(syntheticSecret), "leaked secret in check line: \(line)")
            #expect(!line.contains(prefix), "leaked prefix in check line: \(line)")
            #expect(!line.contains("TESTFAKE0000"), "leaked body in check line: \(line)")
        }
    }
}
