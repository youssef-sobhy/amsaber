import Foundation

/// Where a domain points, compared with the servers its app runs on.
enum DNSState: Hashable {
    case server              // resolves to one of the app's servers
    case cdn(String)         // behind a CDN/proxy (e.g. Cloudflare), so it can't be compared
    case elsewhere([String]) // resolves to other addresses
    case noRecord
}

enum DNS {
    /// IPv4 addresses for a name, through the system resolver.
    static func resolve(_ name: String) async -> [String] {
        if isIPv4(name) { return [name] }
        return await Task.detached {
            var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                                 ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
            var res: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(name, nil, &hints, &res) == 0, let first = res else { return [] }
            defer { freeaddrinfo(first) }
            var out: [String] = []
            var p: UnsafeMutablePointer<addrinfo>? = first
            while let ai = p {
                if let sa = ai.pointee.ai_addr {
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                        var addr = sin.pointee.sin_addr
                        _ = inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN))
                    }
                    let ip = String(cString: buf)
                    if !out.contains(ip) { out.append(ip) }
                }
                p = ai.pointee.ai_next
            }
            return out
        }.value
    }

    /// Compares a domain's addresses with its servers' addresses.
    /// Returns nil when there's nothing fair to compare (no servers, or servers on private addresses).
    static func state(domainIPs: [String], serverIPs: [String]) -> DNSState? {
        if domainIPs.isEmpty { return .noRecord }
        if let cdn = domainIPs.lazy.compactMap(cdnName).first { return .cdn(cdn) }
        guard !serverIPs.isEmpty, !serverIPs.contains(where: isPrivate) else { return nil }
        return domainIPs.contains(where: serverIPs.contains) ? .server : .elsewhere(domainIPs)
    }

    // MARK: Addresses

    static func isIPv4(_ s: String) -> Bool { ipv4(s) != nil }

    static func ipv4(_ s: String) -> UInt32? {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        guard p.count == 4 else { return nil }
        var v: UInt32 = 0
        for x in p { guard let n = UInt32(x), n < 256, !x.isEmpty else { return nil }; v = v << 8 | n }
        return v
    }

    static func inRange(_ ip: String, _ cidr: String) -> Bool {
        let parts = cidr.split(separator: "/")
        guard parts.count == 2, let a = ipv4(ip), let base = ipv4(String(parts[0])), let bits = UInt32(parts[1]) else { return false }
        let mask: UInt32 = bits == 0 ? 0 : ~UInt32(0) << (32 - bits)
        return a & mask == base & mask
    }

    /// RFC 1918, CGNAT/Tailscale (100.64/10) and link-local.
    static func isPrivate(_ ip: String) -> Bool {
        ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10", "169.254.0.0/16", "127.0.0.0/8"].contains { inRange(ip, $0) }
    }

    /// Cloudflare's published IPv4 ranges (cloudflare.com/ips-v4).
    static let cloudflare = ["173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22", "141.101.64.0/18",
                             "108.162.192.0/18", "190.93.240.0/20", "188.114.96.0/20", "197.234.240.0/22", "198.41.128.0/17",
                             "162.158.0.0/15", "104.16.0.0/13", "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22"]

    static func cdnName(_ ip: String) -> String? {
        cloudflare.contains { inRange(ip, $0) } ? "Cloudflare" : nil
    }
}
