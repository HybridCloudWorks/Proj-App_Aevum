import Foundation

/// What can go wrong, in words the person can act on.
enum AevumError: LocalizedError, Equatable {
    case offline
    case notAllowed
    case invitationNotValid
    case alreadyInFamily
    case ownsSharedArchive
    case unreadableImage
    case archiveFull
    case appleSignInFailed
    case accountMismatch
    case purchaseFailed
    case purchaseNotConfirmed
    case purchaseRefused
    case planUsedElsewhere
    case exportNeedsSpace
    case exportNotWritten
    case storyNotWritten
    case unavailable

    var errorDescription: String? {
        switch self {
        case .offline:
            "Aevum couldn't reach the archive. Check your connection and try again."
        case .notAllowed:
            "You don't have permission to do that in this family."
        case .invitationNotValid:
            "That invitation doesn't work. It may have been used, withdrawn or run out. Ask for a new one."
        case .alreadyInFamily:
            "You are already in this family."
        case .ownsSharedArchive:
            "Other people use this archive. Hand it over to one of them first, or delete it for everyone."
        case .unreadableImage:
            "That file couldn't be read as a photo."
        case .archiveFull:
            "This archive has no room for that."
        case .appleSignInFailed:
            "Sign in with Apple didn't finish. Try again."
        case .accountMismatch:
            "That is a different Apple Account from the one you use with Aevum."
        case .purchaseFailed:
            "The App Store couldn't finish the purchase. Try again in a moment."
        case .purchaseNotConfirmed:
            "Apple has your purchase, but Aevum hasn't recorded it yet. It checks again whenever you open the app."
        case .purchaseRefused:
            "Aevum couldn't confirm this purchase, so the plan isn't on. If Apple charged you, you can ask Apple for a refund."
        case .planUsedElsewhere:
            "The plan you pay for belongs to another archive."
        case .exportNeedsSpace:
            "There isn't enough room there for the whole archive. Make room, or choose another place."
        case .exportNotWritten:
            "Aevum couldn't write in that folder. It may be read-only, or the drive may be gone."
        case .storyNotWritten:
            "Apple Intelligence couldn't write a story from these facts. Try again, or write the first lines yourself."
        case .unavailable:
            "Something went wrong. Try again in a moment."
        }
    }
}
