import Foundation

enum ChannelError: LocalizedError {
    case notAChannel
    case pageUnavailable
    case feedUnavailable

    var errorDescription: String? {
        switch self {
        case .notAChannel: "That doesn't look like a YouTube channel link. Try one like youtube.com/@name."
        case .pageUnavailable: "Couldn't open that channel. Check the link and your internet."
        case .feedUnavailable: "YouTube's video list for this channel isn't responding right now. Try again later."
        }
    }
}

/// One video from a channel's public feed.
struct FeedEntry: Sendable {
    var videoID: String
    var title: String
    var published: Date
    var isShort: Bool
}

/// Reads channels from YouTube's free public RSS feeds. No API key, no
/// account, and nothing runs unless you tap Refresh.
enum ChannelFeed {
    struct ChannelInfo: Sendable {
        var id: String
        var title: String
        var avatarURL: String?
    }

    private static let channelIDPattern = #"UC[A-Za-z0-9_-]{22}"#

    // MARK: - Adding a channel

    /// Accepts @handle, youtube.com/@handle, /channel/UC…, /c/name,
    /// /user/name, or a link to any video of the channel.
    static func resolve(_ input: String) async throws -> ChannelInfo {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ChannelError.notAChannel }

        var channelID: String?
        if let match = firstMatch("^" + channelIDPattern + "$", in: text) {
            channelID = match
        } else if text.contains("/channel/"), let match = firstMatch(channelIDPattern, in: text) {
            channelID = match
        }

        if channelID == nil {
            let pageURL: URL?
            let lower = text.lowercased()
            if lower.contains("watch?") || lower.contains("youtu.be/") || lower.contains("/shorts/") || lower.contains("/live/"),
               let videoID = YouTubeLink.videoID(from: text) {
                pageURL = URL(string: "https://www.youtube.com/watch?v=\(videoID)")
            } else if text.hasPrefix("@") {
                pageURL = URL(string: "https://www.youtube.com/\(text)")
            } else if lower.contains("youtube.com/") {
                pageURL = URL(string: text.hasPrefix("http") ? text : "https://\(text)")
            } else if !text.contains("/"), !text.contains(" ") {
                pageURL = URL(string: "https://www.youtube.com/@\(text)")
            } else {
                pageURL = nil
            }
            guard let pageURL else { throw ChannelError.notAChannel }
            let html = try await page(pageURL)
            channelID = firstMatch(#"<link rel="canonical" href="https://www\.youtube\.com/channel/("# + channelIDPattern + ")", in: html, group: 1)
                ?? firstMatch(#""externalId":"("# + channelIDPattern + ")", in: html, group: 1)
                ?? firstMatch(#""channelId":"("# + channelIDPattern + ")", in: html, group: 1)
        }
        guard let id = channelID else { throw ChannelError.notAChannel }

        // Name and picture come from the channel's own page.
        var title: String?
        var avatar: String?
        if let html = try? await page(URL(string: "https://www.youtube.com/channel/\(id)")!) {
            title = firstMatch(#"<meta property="og:title" content="([^"]*)""#, in: html, group: 1).map(decodeEntities)
            avatar = firstMatch(#"<meta property="og:image" content="([^"]*)""#, in: html, group: 1)
        }
        if title == nil, let fetched = try? await feed(channelID: id) {
            title = fetched.title
        }
        return ChannelInfo(id: id, title: title ?? "YouTube channel", avatarURL: avatar)
    }

    // MARK: - Refreshing

    /// The channel's latest videos (about 15), from its RSS feed. Falls back
    /// to the "uploads" playlist feed when the channel feed is down.
    static func feed(channelID: String) async throws -> (title: String?, entries: [FeedEntry]) {
        let uploads = "UU" + channelID.dropFirst(2)
        let urls = [
            "https://www.youtube.com/feeds/videos.xml?channel_id=\(channelID)",
            "https://www.youtube.com/feeds/videos.xml?playlist_id=\(uploads)",
        ]
        for address in urls {
            guard let url = URL(string: address) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue(YouTubePage.browserUserAgent, forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let parser = FeedParser(data: data)
            if parser.parse() { return (parser.feedTitle, parser.entries) }
        }
        throw ChannelError.feedUnavailable
    }

    /// Video lengths from the channel's Videos page (one request per channel).
    /// RSS doesn't include them. Best effort: returns what it finds.
    static func durations(channelID: String) async -> [String: Int] {
        guard let url = URL(string: "https://www.youtube.com/channel/\(channelID)/videos"),
              let html = try? await page(url) else { return [:] }
        let pattern = #"i\.ytimg\.com/vi/([A-Za-z0-9_-]{11})/[^"]*"[^\]]{0,400}\]\},"overlays":\[\{"thumbnailBottomOverlayViewModel":\{"badges":\[\{"thumbnailBadgeViewModel":\{"text":"([\d:]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        var result: [String: Int] = [:]
        let range = NSRange(html.startIndex..., in: html)
        for match in regex.matches(in: html, range: range) {
            guard let idRange = Range(match.range(at: 1), in: html),
                  let timeRange = Range(match.range(at: 2), in: html),
                  let seconds = GeminiTranscriber.parseTime(String(html[timeRange])) else { continue }
            result[String(html[idRange])] = Int(seconds)
        }
        return result
    }

    // MARK: - Helpers

    private static func page(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue(YouTubePage.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("CONSENT=YES+cb; SOCS=CAI", forHTTPHeaderField: "Cookie")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { throw ChannelError.pageUnavailable }
        return html
    }

    private static func firstMatch(_ pattern: String, in text: String, group: Int = 0) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: group), in: text) else { return nil }
        return String(text[range])
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}

/// Reads the Atom XML of a YouTube feed.
private final class FeedParser: NSObject, XMLParserDelegate {
    private let parser: XMLParser
    private(set) var entries: [FeedEntry] = []
    private(set) var feedTitle: String?

    private var inEntry = false
    private var text = ""
    private var videoID = ""
    private var title = ""
    private var published: Date?
    private var isShort = false

    private static let dateFormatter = ISO8601DateFormatter()

    init(data: Data) {
        parser = XMLParser(data: data)
        super.init()
        parser.delegate = self
    }

    func parse() -> Bool { parser.parse() }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "entry" {
            inEntry = true
            videoID = ""
            title = ""
            published = nil
            isShort = false
        } else if inEntry, name == "link", let href = attributes["href"], href.contains("/shorts/") {
            isShort = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if inEntry {
            switch name {
            case "yt:videoId", "videoId": videoID = value
            case "title": title = value
            case "published": published = Self.dateFormatter.date(from: value)
            case "entry":
                if !videoID.isEmpty {
                    entries.append(FeedEntry(videoID: videoID, title: title, published: published ?? .now, isShort: isShort))
                }
                inEntry = false
            default: break
            }
        } else if name == "title", feedTitle == nil {
            feedTitle = value
        }
        text = ""
    }
}
