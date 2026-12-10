import AVFoundation
import Foundation

/// Plays YouTube audio straight away, the way YouTube itself does: instead
/// of downloading the whole file first, Sunlo reads the file's index (a few
/// KB) and gives the iPhone's player an HLS playlist of small pieces. The
/// player then fetches only what it needs: the first seconds to start, or
/// the piece you jump to.
enum HLSStream {
    enum Failure: Error { case noIndex }

    struct Playlist {
        var data: Data
        var duration: Double
    }

    static func playlist(for streamURL: URL) async throws -> Playlist {
        var head = try await AudioFetcher.range(of: streamURL, from: 0, to: 65_535)
        var boxes = parseBoxes(head)
        guard let moov = boxes.first(where: { $0.type == "moov" }) else { throw Failure.noIndex }
        guard var sidx = boxes.first(where: { $0.type == "sidx" }) else { throw Failure.noIndex }
        if sidx.end > head.count {
            // A very long video: its index runs past the first 64 KB.
            head = try await AudioFetcher.range(of: streamURL, from: 0, to: sidx.end - 1)
            boxes = parseBoxes(head)
            guard let full = boxes.first(where: { $0.type == "sidx" }), full.end <= head.count else { throw Failure.noIndex }
            sidx = full
        }

        let index = try parseSidx(head, box: sidx)
        guard !index.references.isEmpty, index.timescale > 0 else { throw Failure.noIndex }

        // Join the small pieces into ~10-second segments.
        var segments: [(offset: Int, size: Int, duration: Double)] = []
        var offset = sidx.end + index.firstOffset
        var current: (offset: Int, size: Int, duration: Double)?
        for reference in index.references {
            let seconds = Double(reference.duration) / Double(index.timescale)
            if var open = current {
                open.size += reference.size
                open.duration += seconds
                current = open
            } else {
                current = (offset, reference.size, seconds)
            }
            offset += reference.size
            if let open = current, open.duration >= 9.5 {
                segments.append(open)
                current = nil
            }
        }
        if let open = current { segments.append(open) }

        let base = streamURL.absoluteString
        let target = Int((segments.map(\.duration).max() ?? 10).rounded(.up))
        var text = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:\(target)
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MAP:URI="\(base)&range=0-\(moov.end - 1)"

        """
        for segment in segments {
            text += "#EXTINF:\(String(format: "%.3f", segment.duration)),\n"
            text += "\(base)&range=\(segment.offset)-\(segment.offset + segment.size - 1)\n"
        }
        text += "#EXT-X-ENDLIST\n"
        return Playlist(data: Data(text.utf8), duration: segments.reduce(0) { $0 + $1.duration })
    }

    // MARK: - Reading the MP4 file's boxes

    struct Box {
        var type: String
        var start: Int
        var end: Int
    }

    private static func parseBoxes(_ data: Data) -> [Box] {
        var boxes: [Box] = []
        var position = 0
        while position + 8 <= data.count {
            var size = Int(readUInt32(data, position))
            let type = String(bytes: data[data.startIndex + position + 4 ..< data.startIndex + position + 8], encoding: .ascii) ?? ""
            if size == 1, position + 16 <= data.count {
                size = Int(readUInt64(data, position + 8))
            }
            guard size >= 8 else { break }
            boxes.append(Box(type: type, start: position, end: position + size))
            if type == "moof" || type == "mdat" { break }      // the index is always before these
            position += size
        }
        return boxes
    }

    private struct SidxIndex {
        var timescale: Int
        var firstOffset: Int
        var references: [(size: Int, duration: Int)]
    }

    private static func parseSidx(_ data: Data, box: Box) throws -> SidxIndex {
        var position = box.start + 8
        guard position + 12 <= data.count else { throw Failure.noIndex }
        let version = data[data.startIndex + position]
        position += 4                                           // version + flags
        position += 4                                           // reference ID
        let timescale = Int(readUInt32(data, position))
        position += 4
        let firstOffset: Int
        if version == 0 {
            position += 4                                       // earliest presentation time
            firstOffset = Int(readUInt32(data, position))
            position += 4
        } else {
            position += 8
            firstOffset = Int(readUInt64(data, position))
            position += 8
        }
        position += 2                                           // reserved
        guard position + 2 <= data.count else { throw Failure.noIndex }
        let count = Int(readUInt16(data, position))
        position += 2
        var references: [(size: Int, duration: Int)] = []
        for _ in 0..<count {
            guard position + 12 <= data.count else { throw Failure.noIndex }
            let sizeField = readUInt32(data, position)
            let duration = Int(readUInt32(data, position + 4))
            references.append((Int(sizeField & 0x7FFF_FFFF), duration))
            position += 12
        }
        return SidxIndex(timescale: timescale, firstOffset: firstOffset, references: references)
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        let i = data.startIndex + offset
        return UInt16(data[i]) << 8 | UInt16(data[i + 1])
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        let i = data.startIndex + offset
        return UInt32(data[i]) << 24 | UInt32(data[i + 1]) << 16 | UInt32(data[i + 2]) << 8 | UInt32(data[i + 3])
    }

    private static func readUInt64(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(readUInt32(data, offset)) << 32 | UInt64(readUInt32(data, offset + 4))
    }
}

/// Hands the playlist to the iPhone's player (it asks for it by a made-up
/// "sunlostream://" address; the audio pieces come straight from YouTube).
final class PlaylistLoader: NSObject, AVAssetResourceLoaderDelegate {
    private let playlist: Data

    init(playlist: Data) {
        self.playlist = playlist
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard loadingRequest.request.url?.scheme == "sunlostream" else { return false }
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(playlist.count)
            info.isByteRangeAccessSupported = false
        }
        if let dataRequest = loadingRequest.dataRequest {
            let start = Int(dataRequest.requestedOffset)
            if start < playlist.count {
                dataRequest.respond(with: playlist.subdata(in: start..<playlist.count))
            }
        }
        loadingRequest.finishLoading()
        return true
    }
}
