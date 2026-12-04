// Profile pictures players upload to Nextendo. `GET /api/avatar?pid=<PID>` answers with a
// public JPEG; it needs the application's `X-Nextendo-Client-Id` and no account token. A
// player without a picture gets a non-200 or an empty body.
import Foundation

public actor NextendoAvatars {
    /// The largest picture accepted; the provider serves small JPEGs.
    public static let sizeLimit = 0x20000
    /// How long a picture, or the lack of one, is trusted before it is asked for again.
    public static let freshness: TimeInterval = 30 * 60

    private struct Entry { let data: Data?; let fetched: Date }
    private let http: any NextendoHTTPClient
    private let directory: URL?
    private let now: @Sendable () -> Date
    private let baseURL: URL
    private var entries: [UInt64: Entry] = [:]
    private var inFlight: [UInt64: Task<Data?, Never>] = [:]

    /// `directory` keeps pictures between launches (nil: memory only).
    public init(http: any NextendoHTTPClient = NextendoURLSessionClient(), directory: URL? = NextendoAvatars.defaultDirectory,
                baseURL: URL = URL(string: "https://nextendo.network")!, now: @escaping @Sendable () -> Date = Date.init) {
        self.http = http; self.directory = directory; self.baseURL = baseURL; self.now = now
    }

    public static var defaultDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("org.nxnative.portstudio/NextendoAvatars", isDirectory: true)
    }

    /// A JPEG or PNG within the size limit; anything else is no picture.
    public static func isPicture(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= sizeLimit else { return false }
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF], png: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        return data.starts(with: jpeg) || data.starts(with: png)
    }

    /// What is known now, without the network: memory, then the disk cache.
    public func cached(_ pid: UInt64) -> Data? {
        if let entry = entries[pid] { return entry.data }
        guard let (data, date) = readDisk(pid) else { return nil }
        entries[pid] = Entry(data: data, fetched: date)
        return data
    }

    /// The player's picture: cached while fresh, else fetched once however many ask.
    /// A failed request keeps the last picture known.
    public func picture(for pid: UInt64, clientID: String) async -> Data? {
        _ = cached(pid)
        if let entry = entries[pid], now().timeIntervalSince(entry.fetched) < Self.freshness { return entry.data }
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pid > 0, !id.isEmpty else { return entries[pid]?.data }
        if let task = inFlight[pid] { return await task.value }
        let request = makeRequest(pid, clientID: id), http = self.http
        let task = Task<Data?, Never> {
            guard let response = try? await http.send(request) else { return nil }
            return response.statusCode == 200 && Self.isPicture(response.data) ? response.data : Data()
        }
        inFlight[pid] = task
        let result = await task.value
        inFlight[pid] = nil
        // Unreachable: keep the last picture known and ask again on a later refresh.
        guard let result else { return entries[pid]?.data }
        let data = result.isEmpty ? nil : result
        entries[pid] = Entry(data: data, fetched: now())
        writeDisk(pid, data)
        return data
    }

    private func makeRequest(_ pid: UInt64, clientID: String) -> URLRequest {
        var parts = URLComponents(url: baseURL.appendingPathComponent("api/avatar"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "pid", value: String(pid))]
        var request = URLRequest(url: parts.url!)
        request.setValue(clientID, forHTTPHeaderField: "X-Nextendo-Client-Id")
        request.setValue("image/jpeg, image/png", forHTTPHeaderField: "Accept")
        return request
    }

    // On disk, `<pid>.jpg` is the picture and an empty `<pid>.none` records that there was
    // none; the file's date is when it was fetched.
    private func files(_ pid: UInt64) -> (picture: URL, none: URL)? {
        directory.map { ($0.appendingPathComponent("\(pid).jpg"), $0.appendingPathComponent("\(pid).none")) }
    }

    private func readDisk(_ pid: UInt64) -> (Data?, Date)? {
        guard let files = files(pid) else { return nil }
        let fm = FileManager.default
        func date(_ url: URL) -> Date? { (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
        if let fetched = date(files.picture), let data = try? Data(contentsOf: files.picture), Self.isPicture(data) { return (data, fetched) }
        if let fetched = date(files.none) { return (nil, fetched) }
        return nil
    }

    private func writeDisk(_ pid: UInt64, _ data: Data?) {
        guard let directory, let files = files(pid) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data {
            try? data.write(to: files.picture, options: .atomic)
            try? fm.removeItem(at: files.none)
        } else {
            try? Data().write(to: files.none, options: .atomic)
            try? fm.removeItem(at: files.picture)
        }
    }
}
