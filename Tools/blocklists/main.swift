// Regenerates Sources/Resources/Blocklists from EasyList + EasyPrivacy (CC BY-SA 3.0).
// Run by hand (LITE download, about 2 MB):
//   swiftc -O Tools/blocklists/main.swift Sources/Core/BlocklistConverter.swift -o /tmp/fs-blocklists && /tmp/fs-blocklists
import Foundation

let sources = ["https://easylist.to/easylist/easylist.txt", "https://easylist.to/easylist/easyprivacy.txt"]
let out = URL(fileURLWithPath: "Sources/Resources/Blocklists", isDirectory: true)
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

var text = ""
for source in sources {
    var request = URLRequest(url: URL(string: source)!)
    request.setValue("FullSurferBlocklistBuilder/1.0", forHTTPHeaderField: "User-Agent")
    let sem = DispatchSemaphore(value: 0)
    var body: String?
    URLSession.shared.dataTask(with: request) { data, _, _ in
        body = data.flatMap { String(data: $0, encoding: .utf8) }
        sem.signal()
    }.resume()
    sem.wait()
    guard let body else { fatalError("Could not download \(source)") }
    text += body + "\n"
}

let rules = BlocklistConverter.convert(text)
let files = BlocklistConverter.chunks(rules, maxPerFile: 40_000)
for (i, chunk) in files.enumerated() {
    let data = try JSONSerialization.data(withJSONObject: chunk)
    try data.write(to: out.appendingPathComponent("blocklist-\(i + 1).json"))
}
let stamp = ISO8601DateFormatter().string(from: Date()).prefix(10)
try "\(stamp) \(rules.count)\n".write(to: out.appendingPathComponent("VERSION"), atomically: true, encoding: .utf8)
print("Wrote \(rules.count) rules in \(files.count) files (\(stamp))")
