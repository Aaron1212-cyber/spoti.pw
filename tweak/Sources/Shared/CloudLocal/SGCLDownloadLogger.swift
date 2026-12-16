import Foundation

@objcMembers
public final class SGCLDownloadLogger: NSObject {
    private static let queue = DispatchQueue(label: "spotifyglass.cloudlocal.download-logger")
    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    // JSON Lines in Application Support/CloudLocal/Logs/downloads.jsonl.
    // Never record passwords, API tokens, master keys, file keys, or authorization headers.
    public static func log(_ event: String, provider: String, itemID: String?, filename: String?,
                           attempt: Int, chunk: Int, chunkCount: Int, host: String?,
                           httpStatus: Int, bytes: Int64, message: String?) {
        queue.async {
            do {
                let documents = try FileManager.default.url(for: .documentDirectory,
                                                             in: .userDomainMask, appropriateFor: nil, create: true)
                let directory = documents.appendingPathComponent("CloudLocal/Logs", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let file = directory.appendingPathComponent("downloads.jsonl")
                NSLog("[CloudLocal][DownloadLogger] Writing download diagnostics to %@", file.path)
                var record: [String: Any] = [
                    "timestamp": dateFormatter.string(from: Date()),
                    "event": event,
                    "provider": provider,
                    "attempt": attempt,
                    "chunk": chunk,
                    "chunkCount": chunkCount,
                    "httpStatus": httpStatus,
                    "bytes": bytes
                ]
                if let itemID { record["itemID"] = itemID }
                if let filename { record["filename"] = filename }
                if let host { record["host"] = host }
                if let message { record["message"] = String(message.prefix(1000)) }
                let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
                var line = data
                line.append(0x0A)
                if FileManager.default.fileExists(atPath: file.path) {
                    let handle = try FileHandle(forWritingTo: file)
                    try handle.seekToEnd()
                    try handle.write(contentsOf: line)
                    try handle.close()
                } else {
                    try line.write(to: file, options: .atomic)
                }
            } catch {
                NSLog("[CloudLocal][DownloadLogger] Could not write diagnostic log: %@", error.localizedDescription)
            }
        }
    }
}