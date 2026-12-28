import SwiftUI

/// On Home: how much is new since this device last looked.
struct NewsCard: View {
    @Environment(FamilySession.self) private var session

    var body: some View {
        if let latest = session.news.first {
            NavigationLink(value: ArchiveItem.news) {
                HomeCard {
                    HStack(spacing: 14) {
                        Image(systemName: "bell").font(.title2).foregroundStyle(.tint).frame(width: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Family news").font(.system(.title3, design: .serif, weight: .semibold))
                            Text(session.words(for: latest))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        if session.unseenNews > 0 {
                            Text(session.unseenNews, format: .number)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.red, in: .capsule)
                                .accessibilityLabel("\(session.unseenNews) new")
                        }
                        Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                .contentShape(.rect(cornerRadius: 20))
                .highlightsOnHover(cornerRadius: 20)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }
}

struct NewsView: View {
    @Environment(FamilySession.self) private var session

    var body: some View {
        List {
            if session.news.isEmpty {
                ContentUnavailableView(
                    "No news yet", systemImage: "bell",
                    description: Text("Photos, stories and comments your relatives add show up here.")
                )
            }
            ForEach(session.news.prefix(200)) { news in
                NavigationLink { destination(news) } label: { NewsRow(news: news) }
            }
        }
        .navigationTitle("Family news")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { session.sawNews() }
    }

    @ViewBuilder
    private func destination(_ news: News) -> some View {
        switch news.what {
        case let .photos(ids): AddedPhotosView(photoIDs: ids)
        case let .record(id, _): RecordView(recordID: id)
        case let .story(id, _): ItemView(itemID: id)
        case let .comment(_, .item(id), _): ItemView(itemID: id)
        case let .comment(_, .person(id), _): PersonView(personID: id)
        }
    }
}

private struct NewsRow: View {
    let news: News

    @Environment(FamilySession.self) private var session

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.words(for: news))
                if case let .comment(_, _, text) = news.what {
                    Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                }
                if case let .photos(ids) = news.what {
                    HStack(spacing: 4) {
                        ForEach(ids.prefix(4), id: \.self) { id in
                            if let photo = session.photos.first(where: { $0.id == id }) {
                                StoredImage(path: photo.gridPath, maximumPixels: 240)
                                    .frame(width: 56, height: 56)
                                    .clipShape(.rect(cornerRadius: 8))
                            }
                        }
                    }
                }
                Text(news.at, format: .relative(presentation: .named)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch news.what {
        case .photos: "photo"
        case .record: "doc.text"
        case .story: "waveform"
        case .comment: "text.bubble"
        }
    }
}

private struct AddedPhotosView: View {
    let photoIDs: [Photo.ID]

    @Environment(FamilySession.self) private var session

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 2)], spacing: 2) {
                ForEach(session.photos.filter { photoIDs.contains($0.id) }) { photo in
                    NavigationLink { PhotoView(photoID: photo.id) } label: {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { StoredImage(path: photo.gridPath, maximumPixels: 600) }
                            .clipped()
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(photo.caption.isEmpty ? "Photo" : photo.caption)
                }
            }
        }
        .navigationTitle(photoIDs.count == 1 ? "1 new photo" : "\(photoIDs.count) new photos")
        .navigationBarTitleDisplayMode(.inline)
    }
}
