import SwiftUI

/// Version and build number, so you can tell an update really installed.
enum BuildInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }
}

/// When the free Apple ID signature runs out.
///
/// Sideloadly puts a small file called `embedded.mobileprovision` inside the
/// app. It contains an `ExpirationDate`, which is the day the app stops
/// opening unless it's re-signed.
enum SigningInfo {
    static let expirationDate: Date? = {
        guard
            let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
            let data = try? Data(contentsOf: url),
            let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return nil }

        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard
            let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
            let dict = plist as? [String: Any]
        else { return nil }

        return dict["ExpirationDate"] as? Date
    }()

    /// Whole days left before the app stops opening.
    static func daysLeft(now: Date = .now) -> Int? {
        guard let expirationDate else { return nil }
        let seconds = expirationDate.timeIntervalSince(now)
        return max(0, Int((seconds / 86_400).rounded(.down)))
    }
}

struct BuildInfoCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Installed and working", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(.green)

            LabeledContent("Version", value: "\(BuildInfo.version) (build \(BuildInfo.build))")

            if let expiry = SigningInfo.expirationDate, let days = SigningInfo.daysLeft() {
                LabeledContent("Re-sign by") {
                    Text(expiry.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                        .foregroundStyle(days <= 2 ? Color.orange : Color.secondary)
                }
                Text(days <= 2
                     ? "Almost expired. Re-sign with Sideloadly soon. Your data stays."
                     : "\(days) days left on this signature.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
