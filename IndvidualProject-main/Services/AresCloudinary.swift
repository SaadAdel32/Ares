import Foundation

/// Uploads photos and videos to Cloudinary (https://cloudinary.com).
///
/// Firebase still keeps the accounts, posts and achievements. Only the media file
/// itself goes to Cloudinary; Firestore stores the https link Cloudinary returns.
///
/// Uploads use an *unsigned upload preset*, so no Cloudinary API key or secret is
/// ever shipped in the app. Set the two values in `Ares-Info.plist`:
///   - CloudinaryCloudName      (your cloud name, from the Cloudinary dashboard)
///   - CloudinaryUploadPreset   (the name of an unsigned upload preset)
/// See CLOUDINARY_SETUP.md. Until both are filled in, the app falls back to the
/// old behaviour (small photos saved inside Firestore, no video posts).
nonisolated enum AresCloudinary {

    enum ResourceType: String {
        case image
        case video
    }

    enum UploadError: LocalizedError {
        case notConfigured
        case fileTooLarge
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured:
                return "Photo and video uploads are not set up yet."
            case .fileTooLarge:
                return "This file is too large to upload. Choose a shorter video or a smaller photo."
            case .failed(let reason):
                return reason
            }
        }
    }

    /// Cloudinary's free plan accepts images up to 10 MB and videos up to 100 MB.
    static let maxImageBytes = 10_000_000
    static let maxVideoBytes = 100_000_000

    // Built-in defaults, used when Ares-Info.plist doesn't have the keys (for example when
    // the project's Info.plist wasn't replaced). Neither value is a secret: the unsigned
    // preset only allows uploads, never reading or deleting media.
    private static let defaultCloudName = "zmu9kq5z"
    private static let defaultUploadPreset = "ares_unsigned"

    static var cloudName: String {
        let value = infoValue("CloudinaryCloudName")
        return value.isEmpty ? defaultCloudName : value
    }
    static var uploadPreset: String {
        let value = infoValue("CloudinaryUploadPreset")
        return value.isEmpty ? defaultUploadPreset : value
    }

    static var isConfigured: Bool {
        !cloudName.isEmpty && !uploadPreset.isEmpty
    }

    /// Uploads in-memory data (photos). Returns the file's https link.
    static func upload(
        data: Data,
        fileName: String,
        mimeType: String,
        type: ResourceType,
        folder: String
    ) async throws -> URL {
        guard isConfigured else { throw UploadError.notConfigured }
        let limit = type == .image ? maxImageBytes : maxVideoBytes
        guard data.count <= limit else { throw UploadError.fileTooLarge }

        let boundary = "AresBoundary-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        field("upload_preset", uploadPreset)
        field("folder", folder)
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        guard let endpoint = URL(string: "https://api.cloudinary.com/v1_1/\(cloudName)/\(type.rawValue)/upload") else {
            throw UploadError.notConfigured
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = type == .video ? 300 : 60

        let (responseData, response) = try await URLSession.shared.upload(for: request, from: body)
        let json = (try? JSONSerialization.jsonObject(with: responseData)) as? [String: Any]

        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let link = json?["secure_url"] as? String,
              let url = URL(string: link) else {
            let reason = ((json?["error"] as? [String: Any])?["message"] as? String)
                ?? "The upload failed. Please try again."
            throw UploadError.failed(reason)
        }
        return url
    }

    /// Uploads a file on disk (videos picked from the photo library).
    static func upload(
        fileURL: URL,
        mimeType: String,
        type: ResourceType,
        folder: String
    ) async throws -> URL {
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let limit = type == .image ? maxImageBytes : maxVideoBytes
        guard size <= limit else { throw UploadError.fileTooLarge }
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        return try await upload(
            data: data,
            fileName: fileURL.lastPathComponent,
            mimeType: mimeType,
            type: type,
            folder: folder
        )
    }

    /// True for links that point at Cloudinary.
    static func isCloudinaryLink(_ value: String) -> Bool {
        value.hasPrefix("https://res.cloudinary.com/")
    }

    /// For Cloudinary photo links, asks Cloudinary for a resized, compressed copy
    /// (auto format and quality, no wider than `width` points on a 3x screen).
    /// Other links are returned unchanged.
    static func displayURL(for value: String, width: CGFloat) -> URL? {
        guard isCloudinaryLink(value), value.contains("/image/upload/") else {
            return URL(string: value)
        }
        let pixels = max(200, min(2000, Int(width * 3)))
        let transformed = value.replacingOccurrences(
            of: "/image/upload/",
            with: "/image/upload/f_auto,q_auto,c_limit,w_\(pixels)/"
        )
        return URL(string: transformed)
    }

    private static func infoValue(_ key: String) -> String {
        let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Placeholders such as "YOUR_CLOUD_NAME" count as not set.
        return value.hasPrefix("YOUR_") ? "" : value
    }
}
