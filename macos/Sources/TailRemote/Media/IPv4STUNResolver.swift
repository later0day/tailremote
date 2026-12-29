import Darwin
import dnssd
import Foundation

struct IPv4STUNEndpoint: Sendable {
    let address: String
    let port: UInt16
}

/// DNS-SD queries have their own serial queue and are deallocated on timeout or
/// cancellation. No unbounded getaddrinfo worker outlives a revoked session.
enum IPv4STUNResolver {
    static func endpoints() async -> [IPv4STUNEndpoint] {
        async let cloudflare = DNSQuery.resolve("stun.cloudflare.com")
        async let google = DNSQuery.resolve("stun.l.google.com")
        let (cf, g) = await (cloudflare, google)
        var result: [IPv4STUNEndpoint] = []
        if let ip = cf.first { result.append(.init(address: ip, port: 3478)) }
        if let ip = g.first { result.append(.init(address: ip, port: 19302)) }
        return result
    }

    private final class DNSQuery: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.reddawn.tailremote.stun-dns")
        private var ref: DNSServiceRef?
        private var continuation: CheckedContinuation<[String], Never>?
        private var finished = false
        private var addresses: [String] = []
        private var timeout: DispatchWorkItem?

        static func resolve(_ name: String) async -> [String] {
            let query = DNSQuery()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    query.queue.async { query.start(name, continuation) }
                }
            } onCancel: {
                query.queue.async { query.finish([]) }
            }
        }

        private func start(_ name: String, _ continuation: CheckedContinuation<[String], Never>) {
            if finished { continuation.resume(returning: []); return }
            self.continuation = continuation
            let rc = DNSServiceGetAddrInfo(&ref, 0, 0, DNSServiceProtocol(kDNSServiceProtocol_IPv4), name, {
                _, flags, _, error, _, address, _, context in
                guard let context else { return }
                let query = Unmanaged<DNSQuery>.fromOpaque(context).takeUnretainedValue()
                guard error == kDNSServiceErr_NoError, let address else { query.finish([]); return }
                if flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0 && address.pointee.sa_family == UInt8(AF_INET) {
                    var a = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &a, &buffer, socklen_t(buffer.count)) != nil {
                        let value = String(cString: buffer)
                        if !query.addresses.contains(value) { query.addresses.append(value) }
                    }
                }
                if flags & DNSServiceFlags(kDNSServiceFlagsMoreComing) == 0 { query.finish(query.addresses) }
            }, Unmanaged.passUnretained(self).toOpaque())
            guard rc == kDNSServiceErr_NoError, let ref,
                  DNSServiceSetDispatchQueue(ref, queue) == kDNSServiceErr_NoError else {
                finish([]); return
            }
            let work = DispatchWorkItem { [weak self] in self?.finish([]) }
            timeout = work
            queue.asyncAfter(deadline: .now() + .milliseconds(1200), execute: work)
        }

        private func finish(_ result: [String]) {
            guard !finished else { return }
            finished = true
            timeout?.cancel()
            timeout = nil
            if let ref { DNSServiceRefDeallocate(ref); self.ref = nil }
            let completion = continuation
            continuation = nil
            completion?.resume(returning: result)
        }
    }
}
