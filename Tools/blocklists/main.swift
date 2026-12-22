// Regenerates Sources/Resources/Blocklists from EasyList + EasyPrivacy (CC BY-SA 3.0).
// Run by hand (LITE download, about 2 MB):
//   swiftc -O Tools/blocklists/main.swift Sources/Core/BlocklistConverter.swift -o /tmp/fs-blocklists && /tmp/fs-blocklists
// Everything is downloaded and checked before the old files are touched. Only the
// blocklist-*.json files and VERSION are replaced; LICENSE stays.
import Foundation

let sources = ["https://easylist.to/easylist/easylist.txt", "https://easylist.to/easylist/easyprivacy.txt"]
let out = URL(fileURLWithPath: "Sources/Resources/Blocklists", isDirectory: true)

var text = ""
for source in sources {
    var request = URLRequest(url: URL(string: source)!)
    request.setValue("FullSurferBlocklistBuilder/1.0", forHTTPHeaderField: "User-Agent")
    let sem = DispatchSemaphore(value: 0)
    var body: String?
    var status = 0
    URLSession.shared.dataTask(with: request) { data, response, _ in
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        body = data.flatMap { String(data: $0, encoding: .utf8) }
        sem.signal()
    }.resume()
    sem.wait()
    guard status == 200, let body, !body.isEmpty else { fatalError("Could not download \(source) (HTTP \(status))") }
    text += body + "\n"
}

let rules = BlocklistConverter.convert(text)
guard rules.count > 10_000 else { fatalError("Only \(rules.count) rules; leaving the old lists alone") }
let files = BlocklistConverter.chunks(rules, maxPerFile: 40_000)
let chunks = try files.map { try JSONSerialization.data(withJSONObject: $0) }

try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for old in try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
where old.pathExtension == "json" || old.lastPathComponent == "VERSION" {
    try FileManager.default.removeItem(at: old)
}
for (i, data) in chunks.enumerated() {
    try data.write(to: out.appendingPathComponent("blocklist-\(i + 1).json"))
}
let stamp = ISO8601DateFormatter().string(from: Date()).prefix(10)
try "\(stamp) \(rules.count)\n".write(to: out.appendingPathComponent("VERSION"), atomically: true, encoding: .utf8)
print("Wrote \(rules.count) rules in \(files.count) files (\(stamp))")
