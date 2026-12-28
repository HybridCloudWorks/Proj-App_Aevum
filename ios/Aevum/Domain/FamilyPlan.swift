import CryptoKit
import Foundation

/// What a family has paid for. One person pays and everybody in the family
/// benefits. The server writes it, after checking Apple's signature.
struct FamilyPlan: Hashable, Sendable {
    /// Paid until then, including the days Apple adds while a payment is retried.
    var expiresAt: Date
    /// False once the payer has canceled. The plan still lasts until `expiresAt`.
    var renews: Bool
    var payerID: String

    func isActive(at moment: Date = Date()) -> Bool { expiresAt > moment }

    /// The same names as in App Store Connect and in the server's settings.
    static let productIDs = ["app.aevum.family.yearly", "app.aevum.family.monthly"]

    /// Travels with a purchase, so a payment for one family can't open another's
    /// plan. Apple only accepts a UUID, and the server derives the same one
    /// (`family_token` in infrastructure/src/functions/family-plans/main.py).
    static func token(for familyID: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("aevum-family:\(familyID)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x50
        bytes[8] = bytes[8] & 0x3F | 0x80
        return NSUUID(uuidBytes: bytes) as UUID
    }
}
