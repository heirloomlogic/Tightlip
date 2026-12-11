import Foundation
import Testing
import TightlipCore

@Suite("renderSecretsEnum — obfuscation")
struct ObfuscatedRenderTests {
    @Test func roundtripsAsciiValue() throws {
        let value = "sk_test_1234567890ABCDEF"
        let out = renderSecretsEnum([(name: "apiKey", value: value)])
        let decoded = try decodeGeneratedProperty(out, propertyName: "apiKey")
        #expect(decoded == value)
    }

    @Test func roundtripsValueWithSpecialChars() throws {
        let value = #"line1\n"with quotes"\nand\\backslashes"#
        let out = renderSecretsEnum([(name: "weird", value: value)])
        let decoded = try decodeGeneratedProperty(out, propertyName: "weird")
        #expect(decoded == value)
    }

    @Test func roundtripsUTF8MultiByteValue() throws {
        let value = "café — naïve résumé 🎉"
        let out = renderSecretsEnum([(name: "name", value: value)])
        let decoded = try decodeGeneratedProperty(out, propertyName: "name")
        #expect(decoded == value)
    }

    @Test func roundtripsEmptyValue() throws {
        let out = renderSecretsEnum([(name: "blank", value: "")])
        let decoded = try decodeGeneratedProperty(out, propertyName: "blank")
        #expect(decoded == "")
    }

    @Test func roundtripsAllSecretsInMultiSecretEnum() throws {
        let pairs: [(name: String, value: String)] = [
            (name: "alpha", value: "AAA"),
            (name: "beta", value: "BBBBBB"),
            (name: "gamma", value: "Γγ - greek small letter gamma"),
        ]
        let out = renderSecretsEnum(pairs)
        for (name, value) in pairs {
            let decoded = try decodeGeneratedProperty(out, propertyName: name)
            #expect(decoded == value, "secret \(name) round-trip failed")
        }
    }

    @Test func sameInputsProduceByteIdenticalOutput() {
        let pairs = [(name: "a", value: "1"), (name: "b", value: "2")]
        let first = renderSecretsEnum(pairs)
        let second = renderSecretsEnum(pairs)
        #expect(first == second)
    }

    @Test func differentValuesYieldDifferentParametersAndWords() throws {
        let firstOut = renderSecretsEnum([(name: "k", value: "value1")])
        let secondOut = renderSecretsEnum([(name: "k", value: "value2")])
        let firstMeta = try extractPropertyMetadata(firstOut, propertyName: "k")
        let secondMeta = try extractPropertyMetadata(secondOut, propertyName: "k")
        #expect(firstMeta.words != secondMeta.words)
        #expect(firstMeta.seed != secondMeta.seed)
        #expect(firstMeta.inc != secondMeta.inc)
        #expect(firstMeta.mix != secondMeta.mix)
    }

    @Test func identicalValuesUnderDifferentNamesUseDistinctKeystreams() throws {
        // Two properties sharing the exact same value in one enum must not produce
        // identical ciphertexts or parameters (prevents cross-secret crib-dragging).
        let shared = "identical_secret_value_for_both_properties"
        let out = renderSecretsEnum([
            (name: "firstKey", value: shared),
            (name: "secondKey", value: shared),
        ])
        let firstMeta = try extractPropertyMetadata(out, propertyName: "firstKey")
        let secondMeta = try extractPropertyMetadata(out, propertyName: "secondKey")
        #expect(firstMeta.words != secondMeta.words)
        #expect(firstMeta.seed != secondMeta.seed)
        #expect(firstMeta.inc != secondMeta.inc)
        #expect(firstMeta.mix != secondMeta.mix)
        #expect(firstMeta.m1 != secondMeta.m1)
        #expect(firstMeta.m2 != secondMeta.m2)
        #expect(try decodeGeneratedProperty(out, propertyName: "firstKey") == shared)
        #expect(try decodeGeneratedProperty(out, propertyName: "secondKey") == shared)
    }

    @Test func longRepeatingPlaintextProducesDistinctWordsAcrossAllBlocks() throws {
        // Ensures the per-secret keystream advances cleanly per 64-bit word rather than
        // cycling on a short period such as 32 bytes.
        let value = String(repeating: "A", count: 96)
        let out = renderSecretsEnum([(name: "longRepeating", value: value)])
        let meta = try extractPropertyMetadata(out, propertyName: "longRepeating")
        #expect(meta.words.count == 12)
        #expect(Set(meta.words).count == 12)
        #expect(try decodeGeneratedProperty(out, propertyName: "longRepeating") == value)
    }

    @Test func allTransformVariantsRoundtripCorrectly() throws {
        let pairs = (0..<24).map { idx in
            (name: "secret_\(idx)", value: "val-\(idx)-0123456789ABCDEF")
        }
        let out = renderSecretsEnum(pairs)
        var variantsSeen: Set<Int> = []
        for (name, value) in pairs {
            let meta = try extractPropertyMetadata(out, propertyName: name)
            variantsSeen.insert(meta.variant)
            #expect(try decodeGeneratedProperty(out, propertyName: name) == value)
        }
        #expect(variantsSeen == [0, 1, 2])
    }

    @Test func plaintextValueDoesNotAppearInOutput() {
        let value = "PLAINTEXT_SHOULD_BE_HIDDEN_12345"
        let out = renderSecretsEnum([(name: "k", value: value)])
        #expect(!out.contains(value))
    }
}
