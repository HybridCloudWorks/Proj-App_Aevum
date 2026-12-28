import Foundation

/// The secret in an invitation: 16 characters, 80 random bits, single use.
/// The alphabet has no I, L, O or U, so a code read aloud is hard to get wrong.
struct InvitationCode: Hashable, Sendable {
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let length = 16

    let rawValue: String

    init?(rawValue: String) {
        guard rawValue.count == Self.length, rawValue.allSatisfy(Self.alphabet.contains) else { return nil }
        self.rawValue = rawValue
    }

    static func random() -> InvitationCode {
        var generator = SystemRandomNumberGenerator()
        let characters = (0..<length).map { _ in alphabet.randomElement(using: &generator)! }
        return InvitationCode(rawValue: String(characters))!
    }

    /// Finds the code in whatever somebody pasted: the code alone, with or
    /// without dashes, or the whole message it came in.
    init?(pastedText: String) {
        let text = pastedText.uppercased()
        let grouped = /[0-9A-Z]{4}(?:-[0-9A-Z]{4}){3}/
        if let match = text.firstMatch(of: grouped) {
            self.init(typed: String(match.output))
        } else {
            self.init(typed: text)
        }
    }

    private init?(typed text: String) {
        let cleaned = text.compactMap { character -> Character? in
            switch character {
            case "O": "0"
            case "I", "L": "1"
            case "-", " ", "\n", "\t": nil
            default: character
            }
        }
        self.init(rawValue: String(cleaned))
    }

    /// ABCD-EFGH-JKMN-PQRS
    var displayText: String {
        stride(from: 0, to: Self.length, by: 4).map { start in
            String(rawValue.dropFirst(start).prefix(4))
        }
        .joined(separator: "-")
    }
}
