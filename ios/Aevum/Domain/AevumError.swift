import Foundation

/// What can go wrong, in words the person can act on.
enum AevumError: LocalizedError, Equatable {
    case offline
    case notAllowed
    case invitationNotValid
    case alreadyInFamily
    case ownsSharedArchive
    case unreadableImage
    case appleSignInFailed
    case accountMismatch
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
        case .appleSignInFailed:
            "Sign in with Apple didn't finish. Try again."
        case .accountMismatch:
            "That is a different Apple Account from the one you use with Aevum."
        case .unavailable:
            "Something went wrong. Try again in a moment."
        }
    }
}
