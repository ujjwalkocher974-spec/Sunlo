import Foundation

/// Pulls the 11-character video ID out of any kind of YouTube link.
enum YouTubeLink {
    private static let idPattern = #"^[A-Za-z0-9_-]{11}$"#

    static func videoID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // A bare ID was pasted.
        if isValidID(trimmed) { return trimmed }

        let withScheme = trimmed.lowercased().hasPrefix("http") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme),
              let host = components.host?.lowercased() else { return nil }

        var candidate: String?
        let parts = components.path.split(separator: "/").map(String.init)

        if host.hasSuffix("youtu.be") {
            candidate = parts.first
        } else if host.contains("youtube.com") || host.contains("youtube-nocookie.com") {
            if let v = components.queryItems?.first(where: { $0.name == "v" })?.value {
                candidate = v
            } else if parts.count >= 2, ["shorts", "live", "embed", "v", "e"].contains(parts[0]) {
                candidate = parts[1]
            }
        }

        guard let id = candidate, isValidID(id) else { return nil }
        return id
    }

    private static func isValidID(_ text: String) -> Bool {
        text.range(of: idPattern, options: .regularExpression) != nil
    }
}
