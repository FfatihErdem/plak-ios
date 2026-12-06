import Foundation

/// Only completed downloads live in this directory. Derive paths again after each app launch
/// because iOS can relocate an application's container when installing an update.
struct OfflineAudio {
    let directory: URL

    func location(_ id: String) -> URL? {
        guard id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
        return directory.appendingPathComponent(id).appendingPathExtension("audio")
    }

    func savedIDs() -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return Set(files.filter { $0.pathExtension == "audio" }.map { $0.deletingPathExtension().lastPathComponent })
    }

    func install(_ temporary: URL, id: String, mime: String, expected: Int64) throws {
        guard let target = location(id) else { throw URLError(.badURL) }
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, expected < 0 || Int64(size) == expected else { throw URLError(.cannotDecodeContentData) }
        let handle = try FileHandle(forReadingFrom: temporary)
        defer { try? handle.close() }
        let prefix = Array(try handle.read(upToCount: 16) ?? Data())
        let recognizable = prefix.starts(with: [0x1a, 0x45, 0xdf, 0xa3]) ||
            prefix.dropFirst(4).starts(with: "ftyp".utf8) || prefix.starts(with: "OggS".utf8) ||
            prefix.starts(with: "fLaC".utf8) || prefix.starts(with: "ID3".utf8) ||
            prefix.starts(with: "RIFF".utf8) || (prefix.count > 1 && prefix[0] == 255 && prefix[1] & 224 == 224)
        guard recognizable, mime.hasPrefix("audio/") || mime == "application/octet-stream" ||
            mime == "application/ogg" else { throw URLError(.cannotDecodeContentData) }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try folder.setResourceValues(options)
        if !fm.fileExists(atPath: target.path) { try fm.moveItem(at: temporary, to: target) }
    }
}
