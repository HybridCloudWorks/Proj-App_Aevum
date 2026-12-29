import Foundation

/// A file ready to upload: a photo, a page or a recording.
struct PreparedFile: Sendable {
    let data: Data
    let contentType: String
    /// "photo.jpg" or "story.m4a".
    let name: String
    var width: Int?
    var height: Int?
    var takenAt: Date?

    init(_ image: PreparedImage) {
        data = image.data
        contentType = image.contentType
        name = "photo.\(image.fileExtension)"
        width = image.width
        height = image.height
        takenAt = image.takenAt
    }

    /// A recording made by `StoryRecorder`.
    init(sound: Data) {
        data = sound
        contentType = "audio/mp4"
        name = "story.m4a"
    }
}

/// Says that a stored file is somebody telling a story and not a picture.
struct Sound: Hashable, Sendable {
    var seconds: Int
    /// The photo they talk about, if it is about one.
    var photoID: String?

    var length: String { Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)) }
}
