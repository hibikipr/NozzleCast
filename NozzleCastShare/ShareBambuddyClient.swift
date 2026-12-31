import Foundation

nonisolated struct ShareFolder: Decodable, Identifiable, Sendable {
    var id: Int
    var name: String
    var parentId: Int?
    var children: [ShareFolder]?

    static func flatten(_ items: [ShareFolder], depth: Int = 0) -> [(folder: ShareFolder, depth: Int)] {
        var output: [(folder: ShareFolder, depth: Int)] = []
        for item in items {
            output.append((item, depth))
            if let children = item.children, !children.isEmpty {
                output.append(contentsOf: flatten(children, depth: depth + 1))
            }
        }
        return output
    }
}

nonisolated struct ShareUploadResult: Decodable, Sendable {
    var id: Int
    var filename: String
    var duplicateOf: Int?
}

nonisolated struct ShareMakerWorldInstance: Decodable, Sendable {
    var id: Int?
    var profileId: Int?
    var title: String?
    var name: String?

    var stableID: Int { profileId ?? id ?? 0 }
    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        if let name, !name.isEmpty { return name }
        return "Profile \(stableID)"
    }
}

nonisolated struct ShareMakerWorldResolve: Decodable, Sendable {
    private struct Design: Decodable, Sendable { var title: String? }

    var modelId: Int
    var profileId: Int?
    var designTitle: String?
    var instances: [ShareMakerWorldInstance]

    enum CodingKeys: String, CodingKey {
        case modelId, profileId, design, instances
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modelId = try c.decode(Int.self, forKey: .modelId)
        profileId = try c.decodeIfPresent(Int.self, forKey: .profileId)
        designTitle = (try? c.decodeIfPresent(Design.self, forKey: .design))?.title
        instances = (try? c.decode([ShareMakerWorldInstance].self, forKey: .instances)) ?? []
    }
}

nonisolated struct ShareMakerWorldImportResult: Decodable, Sendable {
    var libraryFileId: Int
    var filename: String
    var wasExisting: Bool
}

nonisolated enum ShareAPIError: LocalizedError, Sendable {
    case http(Int, String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .http(let code, let detail):
            if let data = detail.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let msg = obj["detail"] as? String, !msg.isEmpty {
                return msg
            }
            return "Server returned HTTP \(code)."
        case .invalidResponse:
            return "Invalid response from server."
        }
    }
}

nonisolated struct ShareBambuddyClient: Sendable {
    let credentials: ShareCredentials

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private func makeRequest(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil, contentType: String? = nil) -> URLRequest {
        var components = URLComponents(url: credentials.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.setValue("Bearer \(credentials.apiKey)", forHTTPHeaderField: "Authorization")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        request.httpBody = body
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ShareAPIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw ShareAPIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    func listFolders() async throws -> [ShareFolder] {
        let data = try await send(makeRequest("api/v1/library/folders"))
        return try Self.makeDecoder().decode([ShareFolder].self, from: data)
    }

    func uploadFile(data fileData: Data, filename: String, folderID: Int?) async throws -> ShareUploadResult {
        let boundary = "NozzleCastShare-\(UUID().uuidString)"
        var body = Data()
        let safeName = filename.replacingOccurrences(of: "\"", with: "_")
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let query = folderID.map { [URLQueryItem(name: "folder_id", value: String($0))] } ?? []
        let request = makeRequest(
            "api/v1/library/files",
            method: "POST",
            query: query,
            body: body,
            contentType: "multipart/form-data; boundary=\(boundary)"
        )
        let responseData = try await send(request)
        return try Self.makeDecoder().decode(ShareUploadResult.self, from: responseData)
    }

    func resolveMakerWorld(url: String) async throws -> ShareMakerWorldResolve {
        let encoded = try JSONSerialization.data(withJSONObject: ["url": url])
        let request = makeRequest("api/v1/makerworld/resolve", method: "POST", body: encoded, contentType: "application/json")
        let responseData = try await send(request)
        return try Self.makeDecoder().decode(ShareMakerWorldResolve.self, from: responseData)
    }

    func importMakerWorld(modelID: Int, profileID: Int?, folderID: Int?) async throws -> ShareMakerWorldImportResult {
        var payload: [String: Any] = ["model_id": modelID, "source_type": "makerworld"]
        if let profileID { payload["profile_id"] = profileID }
        if let folderID { payload["folder_id"] = folderID }
        let encoded = try JSONSerialization.data(withJSONObject: payload)
        let request = makeRequest("api/v1/makerworld/import", method: "POST", body: encoded, contentType: "application/json")
        let responseData = try await send(request)
        return try Self.makeDecoder().decode(ShareMakerWorldImportResult.self, from: responseData)
    }
}
