import Foundation

struct ClientRequest {
    let host: String
    let port: UInt16
    let connect: Bool
    let length: Int
    let isPAC: Bool
    private let firstLine: String
    private var fields: [String] = []

    var destination: String { "\(host):\(port)" }

    init(header: Data, localPort: UInt16) throws {
        let bad = Problem("请求格式无效")
        guard let raw = String(data: header, encoding: .utf8) else { throw bad }
        var lines = raw.components(separatedBy: "\r\n")
        let words = lines.removeFirst().components(separatedBy: " ")
        guard words.count == 3, ["HTTP/1.0", "HTTP/1.1"].contains(words[2]),
              !words[0].isEmpty, words[0].utf8.allSatisfy({ (65...90).contains($0) || $0 == 45 }),
              words[1].utf8.allSatisfy({ $0 >= 33 && $0 != 127 }) else { throw bad }
        connect = words[0] == "CONNECT"
        isPAC = words[0] == "GET" && words[1] == "/routepin.pac"
        let authority: String
        if isPAC {
            authority = "127.0.0.1:\(localPort)"
        } else if connect {
            authority = words[1]
        } else {
            guard words[1].hasPrefix("http://"), !words[1].contains("\\"),
                  !words[1].contains("#") else { throw bad }
            authority = String(words[1].dropFirst(7).prefix { $0 != "/" && $0 != "?" })
        }
        let components = authority.components(separatedBy: ":")
        guard components.count == 2 || (components.count == 1 && !connect),
              IPv4Range.address(components[0]) != nil,
              let number = UInt16(components.count == 2 ? components[1] : "80"), number > 0,
              components.count == 1 || String(number) == components[1] else { throw bad }
        host = components[0]
        port = number
        firstLine = "\(words[0]) \(words[1]) HTTP/1.1"
        var hasHost = false
        var size: Int?
        for line in lines {
            guard let index = line.firstIndex(of: ":") else { throw bad }
            let name = line[..<index].lowercased()
            let value = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) ||
                "!#$%&'*+-.^_~|".utf8.contains($0) }),
                  line.utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }) else { throw bad }
            switch name {
            case "host":
                guard !hasHost, value == authority || (number == 80 && !connect && (value == host || value == "\(host):80")) else {
                    throw bad
                }
                hasHost = true
            case "content-length":
                guard size == nil, !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
                      let bytes = Int(value), !connect || bytes == 0 else { throw bad }
                size = bytes
            case "transfer-encoding", "upgrade", "trailer":
                // A single framed HTTP request per connection prevents credential reuse for another target.
                throw bad
            case "proxy-authorization", "proxy-connection", "connection", "keep-alive", "te", "expect":
                break
            default:
                if !connect { fields.append(line) }
            }
        }
        guard hasHost else { throw bad }
        length = size ?? 0
        fields.insert("Host: \(authority)", at: 0)
        if !connect {
            if let size { fields.append("Content-Length: \(size)") }
            fields.append("Connection: close")
            fields.append("Proxy-Connection: close")
        }
    }

    func upstreamHeader(server: Endpoint, password: String?) throws -> Data {
        var lines = [firstLine] + fields
        if !server.username.isEmpty {
            guard let password else { throw Problem("请在代理服务器中补充密码") }
            let value = Data("\(server.username):\(password)".utf8).base64EncodedString()
            lines.append("Proxy-Authorization: Basic \(value)")
        }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }
}

struct HeaderBuffer {
    static let separator = Data([13, 10, 13, 10])
    private var buffer = Data()

    mutating func append(_ bytes: Data) throws -> (header: Data, remaining: Data)? {
        let start = max(0, buffer.count - 3)
        buffer.append(bytes)
        guard let end = buffer.range(of: Self.separator, in: start..<buffer.count) else {
            if buffer.count > 65536 { throw Problem("请求头过大") }
            return nil
        }
        guard end.lowerBound <= 65536 else { throw Problem("请求头过大") }
        return (Data(buffer[..<end.lowerBound]), Data(buffer[end.upperBound...]))
    }
}
