import CryptoKit
import Foundation

struct RemoteIPAManifest: Decodable {
    let appName: String
    let appVersion: String
    let bundleIdentifier: String
    let fileName: String
    let sizeBytes: Int64
    let sha256: String
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case appName
        case appVersion
        case bundleIdentifier
        case fileName
        case sizeBytes
        case sha256
        case updatedAt
    }
}

enum RemoteIPAClient {
    static let maximumPackageSize: Int64 = 450 * 1024 * 1024

    static func fetchLatest() async throws -> RemoteIPAManifest {
        let url = try baseURL().appendingPathComponent("api").appendingPathComponent("latest")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response: response, expectedHost: url.host)

        let manifest = try JSONDecoder().decode(RemoteIPAManifest.self, from: data)
        guard
            manifest.sizeBytes > 0,
            manifest.sizeBytes <= maximumPackageSize,
            manifest.sha256.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil,
            manifest.bundleIdentifier.range(of: "^[A-Za-z0-9][A-Za-z0-9.-]{1,254}$", options: .regularExpression) != nil
        else {
            throw RemoteIPAError.invalidManifest
        }
        return manifest
    }

    static func fetchLatestVerifiedIPA() async throws -> (manifest: RemoteIPAManifest, fileURL: URL) {
        for _ in 0..<3 {
            let manifest = try await fetchLatest()
            do {
                return (manifest, try await downloadVerifiedIPA(for: manifest))
            } catch RemoteIPAError.publicationChanged {
                continue
            }
        }
        throw RemoteIPAError.publicationChanged
    }

    static func downloadVerifiedIPA(for manifest: RemoteIPAManifest) async throws -> URL {
        let base = try baseURL()
        guard let expectedHost = base.host else { throw RemoteIPAError.invalidConfiguration }
        let url = base
            .appendingPathComponent("api")
            .appendingPathComponent("ipa")
            .appendingPathComponent(manifest.sha256.lowercased())
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let fileManager = FileManager.default
        let cacheDirectory = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LopfinderRemoteIPA", isDirectory: true)
        try fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let cachedFile = cacheDirectory.appendingPathComponent("\(manifest.sha256.lowercased()).ipa")

        if fileManager.fileExists(atPath: cachedFile.path),
           try fileSize(at: cachedFile) == manifest.sizeBytes,
           try sha256(fileAt: cachedFile).caseInsensitiveCompare(manifest.sha256) == .orderedSame {
            return cachedFile
        }
        try? fileManager.removeItem(at: cachedFile)

        let partialFile = cacheDirectory.appendingPathComponent("\(UUID().uuidString).partial")
        defer { try? fileManager.removeItem(at: partialFile) }

        let downloader = LimitedRemoteIPADownload(
            destination: partialFile,
            maximumBytes: maximumPackageSize,
            expectedHost: expectedHost
        )
        let (response, receivedBytes) = try await downloader.start(request)
        try validate(response: response, expectedHost: expectedHost)

        guard receivedBytes == manifest.sizeBytes, try fileSize(at: partialFile) == manifest.sizeBytes else {
            throw RemoteIPAError.sizeMismatch
        }
        guard try sha256(fileAt: partialFile).caseInsensitiveCompare(manifest.sha256) == .orderedSame else {
            throw RemoteIPAError.hashMismatch
        }

        try fileManager.moveItem(at: partialFile, to: cachedFile)
        return cachedFile
    }

    private static func baseURL() throws -> URL {
        guard
            let configured = Bundle.main.object(forInfoDictionaryKey: "LopfinderRemoteAPIBaseURL") as? String,
            let url = URL(string: configured.trimmingCharacters(in: .whitespacesAndNewlines)),
            url.scheme?.lowercased() == "https",
            let host = url.host,
            !host.isEmpty,
            url.user == nil,
            url.password == nil,
            url.query == nil,
            url.fragment == nil
        else {
            throw RemoteIPAError.invalidConfiguration
        }
        return url
    }

    private static func validate(response: URLResponse, expectedHost: String?) throws {
        guard
            let http = response as? HTTPURLResponse,
            (200...299).contains(http.statusCode),
            let finalURL = http.url,
            finalURL.scheme?.lowercased() == "https",
            finalURL.host?.caseInsensitiveCompare(expectedHost ?? "") == .orderedSame
        else {
            if let http = response as? HTTPURLResponse, http.statusCode == 404 {
                throw RemoteIPAError.noPublishedIPA
            }
            throw RemoteIPAError.serverUnavailable
        }
    }

    private static func fileSize(at url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values.fileSize ?? -1)
    }

    private static func sha256(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            guard let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

private final class LimitedRemoteIPADownload: NSObject, URLSessionDataDelegate {
    private let destination: URL
    private let maximumBytes: Int64
    private let expectedHost: String

    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<(URLResponse, Int64), Error>?
    private var output: FileHandle?
    private var response: URLResponse?
    private var receivedBytes: Int64 = 0
    private var finished = false

    init(destination: URL, maximumBytes: Int64, expectedHost: String) {
        self.destination = destination
        self.maximumBytes = maximumBytes
        self.expectedHost = expectedHost
    }

    func start(_ request: URLRequest) async throws -> (URLResponse, Int64) {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(URLResponse, Int64), Error>) in
            self.continuation = continuation

            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.timeoutIntervalForRequest = 180
            configuration.timeoutIntervalForResource = 600
            let delegateQueue = OperationQueue()
            delegateQueue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
            self.session = session

            let task = session.dataTask(with: request)
            self.task = task
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            _finish(.failure(RemoteIPAError.serverUnavailable))
            return
        }
        if http.statusCode == 404 || http.statusCode == 409 {
            completionHandler(.cancel)
            _finish(.failure(RemoteIPAError.publicationChanged))
            return
        }
        guard
            (200...299).contains(http.statusCode),
            let responseURL = http.url,
            responseURL.scheme?.lowercased() == "https",
            responseURL.host?.caseInsensitiveCompare(expectedHost) == .orderedSame
        else {
            completionHandler(.cancel)
            _finish(.failure(RemoteIPAError.serverUnavailable))
            return
        }
        guard response.expectedContentLength <= 0 || response.expectedContentLength <= maximumBytes else {
            completionHandler(.cancel)
            _finish(.failure(RemoteIPAError.downloadTooLarge))
            return
        }

        do {
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                throw RemoteIPAError.fileWriteFailed
            }
            output = try FileHandle(forWritingTo: destination)
            self.response = response
            completionHandler(.allow)
        } catch {
            completionHandler(.cancel)
            _finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard Int64(data.count) <= maximumBytes - receivedBytes else {
            dataTask.cancel()
            _finish(.failure(RemoteIPAError.downloadTooLarge))
            return
        }
        guard let output else {
            dataTask.cancel()
            _finish(.failure(RemoteIPAError.fileWriteFailed))
            return
        }

        do {
            try output.write(contentsOf: data)
            receivedBytes += Int64(data.count)
        } catch {
            dataTask.cancel()
            _finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !finished else { return }
        if let error {
            _finish(.failure(error))
        } else if let response {
            _finish(.success((response, receivedBytes)))
        } else {
            _finish(.failure(RemoteIPAError.serverUnavailable))
        }
    }

    private func _finish(_ result: Result<(URLResponse, Int64), Error>) {
        guard !finished else { return }
        finished = true
        try? output?.close()
        output = nil

        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(with: result)

        let session = self.session
        self.session = nil
        session?.finishTasksAndInvalidate()
    }
}

private enum RemoteIPAError: LocalizedError {
    case invalidConfiguration
    case invalidManifest
    case noPublishedIPA
    case publicationChanged
    case serverUnavailable
    case sizeMismatch
    case hashMismatch
    case downloadTooLarge
    case fileWriteFailed

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration:
            return "O endereço HTTPS do serviço de IPA não foi configurado corretamente."
        case .invalidManifest:
            return "O servidor retornou metadados inválidos para a IPA."
        case .noPublishedIPA:
            return "Ainda não há uma IPA publicada no serviço remoto."
        case .publicationChanged:
            return "A IPA foi atualizada durante a consulta. Toque em verificar novamente."
        case .serverUnavailable:
            return "Não foi possível acessar o servidor Lopfinder. Confira a conexão e tente novamente."
        case .sizeMismatch:
            return "O tamanho da IPA baixada não corresponde ao manifesto do servidor."
        case .hashMismatch:
            return "A verificação de integridade da IPA falhou. O arquivo não será instalado."
        case .downloadTooLarge:
            return "A IPA excede o limite seguro de 450 MiB."
        case .fileWriteFailed:
            return "Não foi possível salvar temporariamente o download da IPA."
        }
    }
}
