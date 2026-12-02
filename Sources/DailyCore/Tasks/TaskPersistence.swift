import Foundation

/// JSON persistence for `TaskList`. A corrupt file is moved aside, never overwritten silently.
public struct TaskPersistence {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    public func load() throws -> TaskList {
        guard FileManager.default.fileExists(atPath: url.path) else { return TaskList() }
        let data = try Data(contentsOf: url)
        do {
            return try decoder.decode(TaskList.self, from: data)
        } catch {
            // If the file cannot be moved aside, fail the load so the caller never saves over it.
            try PrivateFile.moveAside(url)
            return TaskList()
        }
    }

    public func save(_ list: TaskList) throws {
        let data = try encoder.encode(list)
        try data.write(to: url, options: .atomic)
    }
}
