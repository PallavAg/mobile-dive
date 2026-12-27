import Compression
import CryptoKit
import Foundation

/// Gets the on-phone model from its public release, part by part. A part that
/// arrived is unpacked into its place at once and never fetched again, so a
/// lost connection or a closed app costs little.
actor MindDownload {
    private let folder: URL, done: URL
    private var finished: Set<String>
    /// Bytes of the parts on their way.
    private var moving = [Int: Int64]()
    private let http: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.timeoutIntervalForRequest = 45
        setup.timeoutIntervalForResource = 3 * 3600
        setup.waitsForConnectivity = true
        setup.httpMaximumConnectionsPerHost = 4
        // Sent as they are, so the bytes counted are the bytes stored.
        setup.httpAdditionalHeaders = ["Accept-Encoding": "identity"]
        return URLSession(configuration: setup)
    }()
    static let bytes = MindFiles.parts.reduce(0) { $0 + $1.size }
    static let unpacked = MindFiles.files.reduce(0) { $0 + $1.size }

    /// `folder` holds the unfinished files and a list of the parts in them.
    init(_ folder: URL) throws {
        self.folder = folder
        done = folder.appending(path: "parts.txt")
        let files = FileManager.default
        // The list belongs to one version of the parts.
        let kept = (try? String(contentsOf: done, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        let known = Set(MindFiles.parts.map(\.sha))
        if !kept.allSatisfy(known.contains) || kept.isEmpty { try? files.removeItem(at: folder) }
        finished = Set(kept).isSubset(of: known) ? Set(kept) : []
        for file in MindFiles.files {
            let path = folder.appending(path: file.path)
            guard !files.fileExists(atPath: path.path) else { continue }
            // Without one of the files, nothing in the list can be trusted.
            finished = []
            try files.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            files.createFile(atPath: path.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            let handle = try FileHandle(forWritingTo: path)
            try handle.truncate(atOffset: UInt64(file.size))
            try handle.close()
        }
        var kept2 = URLResourceValues(), place = folder
        kept2.isExcludedFromBackup = true
        try place.setResourceValues(kept2)
    }
    /// How much is here, in bytes to download.
    var arrived: Int64 {
        MindFiles.parts.reduce(Int64(0)) { $0 + (finished.contains($1.sha) ? Int64($1.size) : 0) } + moving.values.reduce(0, +)
    }

    func run() async throws {
        defer { http.finishTasksAndInvalidate() }
        let missing = MindFiles.parts.indices.filter { !finished.contains(MindFiles.parts[$0].sha) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = missing.makeIterator()
            for _ in 0..<3 { if let index = next.next() { group.addTask { try await self.fetch(index) } } }
            while try await group.next() != nil { if let index = next.next() { group.addTask { try await self.fetch(index) } } }
        }
    }
    private func fetch(_ index: Int) async throws {
        let part = MindFiles.parts[index]
        var tries = 0
        while true {
            do {
                let file = try await get(index)
                defer { try? FileManager.default.removeItem(at: file); moving[index] = nil }
                let folder = folder
                try await Task.detached(priority: .userInitiated) { try Self.unpack(file, index: index, into: folder) }.value
                finished.insert(part.sha)
                try Data(finished.joined(separator: "\n").utf8).write(to: done, options: .atomic)
                MindLog.add("part \(index + 1) of \(MindFiles.parts.count) is here")
                return
            } catch {
                moving[index] = nil
                try Task.checkCancellation()
                tries += 1
                MindLog.add("part \(index + 1) failed, try \(tries): \((error as? FlightFault).map { $0.message + " " + ($0.trace ?? "") } ?? "\((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)")")
                guard tries < 5 else { throw error }
                try await Task.sleep(for: .seconds(2 * tries))
            }
        }
    }
    private func get(_ index: Int) async throws -> URL {
        let part = MindFiles.parts[index]
        let watch = Watch(most: Int64(part.size)) { [weak self] count in Task { await self?.moved(index, count) } }
        let file: URL, response: URLResponse
        do {
            (file, response) = try await http.download(from: URL(string: MindFiles.release + part.name)!, delegate: watch)
        } catch let error as URLError where error.code == .cancelled {
            // Stopped by the owner, or by the watch.
            try Task.checkCancellation()
            throw FlightFault.session("Part of the AI arrived damaged. Try again.").traced("not the listed \(part.size) bytes")
        }
        watch.stop()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: file)
            throw FlightFault.session("GitHub didn’t send the AI. Try again later.").traced("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        return file
    }
    private func moved(_ index: Int, _ count: Int64) { if !finished.contains(MindFiles.parts[index].sha) { moving[index] = count } }

    /// Checks one part, then writes it to where it belongs.
    static func unpack(_ file: URL, index: Int, into folder: URL) throws {
        let part = MindFiles.parts[index]
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hash = SHA256()
        while let piece = try input.read(upToCount: 1 << 20), !piece.isEmpty { hash.update(data: piece) }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == part.sha else {
            throw FlightFault.session("Part of the AI arrived damaged. Try again.")
        }
        try input.seek(toOffset: 0)
        var at = index * MindFiles.size
        let wanted = min(MindFiles.size, unpacked - at), end = at + wanted
        let filter = try InputFilter(.decompress, using: .lzfse) { (count: Int) -> Data? in try input.read(upToCount: count) }
        while let piece = try filter.readData(ofLength: 1 << 20), !piece.isEmpty {
            guard at + piece.count <= end else { throw FlightFault.session("Part of the AI arrived damaged. Try again.") }
            try write(piece, at: at, into: folder)
            at += piece.count
        }
        guard at == end else { throw FlightFault.session("Part of the AI arrived damaged. Try again.") }
    }
    /// The files lie end to end, so a piece can end one and begin the next.
    private static func write(_ piece: Data, at place: Int, into folder: URL) throws {
        var start = 0
        for file in MindFiles.files {
            let from = max(place, start), to = min(place + piece.count, start + file.size)
            if from < to {
                let handle = try FileHandle(forWritingTo: folder.appending(path: file.path))
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(from - start))
                try handle.write(contentsOf: piece[(piece.startIndex + from - place)..<(piece.startIndex + to - place)])
            }
            start += file.size
        }
    }

    /// Says how far one download is, a few times a second, and stops one that
    /// is larger than its part, before it fills the phone.
    private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let most: Int64
        private let tell: @Sendable (Int64) -> Void
        private var clock: Task<Void, Never>?
        init(most: Int64, _ tell: @escaping @Sendable (Int64) -> Void) { self.most = most; self.tell = tell }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let tell = tell, most = most
            clock = Task { [weak task] in
                while !Task.isCancelled, let task, task.state != .completed {
                    // Compressed, it could unpack to any size.
                    let coding = (task.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Encoding") ?? "identity"
                    guard coding.lowercased() == "identity", max(task.countOfBytesReceived, task.countOfBytesExpectedToReceive) <= most else {
                        task.cancel()
                        return
                    }
                    tell(task.countOfBytesReceived)
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
        }
        func stop() { clock?.cancel() }
    }
}
