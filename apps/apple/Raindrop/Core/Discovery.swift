import dnssd
import Foundation

/// Finding the person's other devices on the network, through Bonjour. The system asks the person first whether the app
/// may use it, and says no here once they have.
final class Discovery: @unchecked Sendable {
    /// Everything below happens on it.
    private let queue = DispatchQueue(label: "com.raindrop.discovery")
    private let kind: String
    private let heard: HeardServices
    private var registering: DNSServiceRef?
    private var browsing: DNSServiceRef?
    /// By the name and the network interface it was found on.
    private var found: [Place: Found] = [:]

    private struct Place: Hashable {
        let name: String
        let interface: UInt32
    }

    init(kind: String, heard: HeardServices) {
        self.kind = kind
        self.heard = heard
    }

    func start(_ own: NetworkService) throws {
        try queue.sync {
            do {
                let records = own.records.reduce(into: Data()) { all, record in
                    let text = Data("\(record.key)=\(record.value)".utf8)
                    all.append(UInt8(text.count))
                    all.append(text)
                }
                let this = Unmanaged.passUnretained(self).toOpaque()
                try begin(&registering) { service in
                    records.withUnsafeBytes { records in
                        DNSServiceRegister(
                            &service, 0, 0, own.name, kind, nil, nil, own.port.bigEndian, UInt16(records.count),
                            records.baseAddress, { _, _, error, _, _, _, this in Discovery.from(this).heed(error) }, this
                        )
                    }
                }
                try begin(&browsing) { service in
                    DNSServiceBrowse(&service, 0, 0, kind, nil, { _, flags, interface, error, name, _, domain, this in
                        let discovery = Discovery.from(this)
                        guard discovery.heed(error), let name, let domain else { return }
                        let isThere = flags & kDNSServiceFlagsAdd != 0
                        let place = Place(name: String(cString: name), interface: interface)
                        discovery.hear(of: place, in: String(cString: domain), isThere: isThere)
                    }, this)
                }
            } catch {
                end()
                throw error
            }
        }
    }

    func stop() { queue.sync(execute: end) }

    private func end() {
        for service in [registering, browsing] { DNSServiceRefDeallocate(service) }
        (registering, browsing) = (nil, nil)
        found.removeAll()
    }

    private static func from(_ this: UnsafeMutableRawPointer?) -> Discovery {
        Unmanaged.fromOpaque(this!).takeUnretainedValue()
    }

    /// Has the system answer on the queue.
    private func begin(_ service: inout DNSServiceRef?, _ ask: (inout DNSServiceRef?) -> DNSServiceErrorType) throws {
        var error = ask(&service)
        if error == kDNSServiceErr_NoError { error = DNSServiceSetDispatchQueue(service, queue) }
        guard error == kDNSServiceErr_NoError else {
            throw PlatformError.Failed(reason: "Bonjour failed (\(error))")
        }
    }

    /// Returns whether all is well.
    @discardableResult
    private func heed(_ error: DNSServiceErrorType) -> Bool {
        if error != kDNSServiceErr_NoError { heard.refused() }
        return error == kDNSServiceErr_NoError
    }

    private func hear(of place: Place, in domain: String, isThere: Bool) {
        guard isThere else {
            found[place] = nil
            if !found.keys.contains(where: { $0.name == place.name }) { heard.lost(name: place.name) }
            return
        }
        let one = Found { [unowned self] in tell(of: place.name) }
        found[place] = one
        let this = Unmanaged.passUnretained(one).toOpaque()
        try? begin(&one.resolving) { service in
            DNSServiceResolve(&service, 0, place.interface, place.name, kind, domain, {
                _, _, interface, error, _, host, port, length, records, this in
                let one = Found.from(this)
                guard error == kDNSServiceErr_NoError, let host else { return }
                one.port = UInt16(bigEndian: port)
                one.records = Found.read(UnsafeBufferPointer(start: records, count: Int(length)))
                one.look(for: host, on: interface)
            }, this)
        }
        one.queue = queue
    }

    /// Everything that is known of the one with this name, on whichever interfaces it is.
    private func tell(of name: String) {
        let all = found.filter { $0.key.name == name }.map(\.value)
        guard let one = all.first(where: { !$0.addresses.isEmpty }) else { return }
        let addresses = Set(all.flatMap(\.addresses)).sorted()
        heard.found(service: NetworkService(name: name, records: one.records, addresses: addresses, port: one.port))
    }

    /// One that was found, on one interface. What it asked for ends with it.
    private final class Found {
        var resolving: DNSServiceRef?
        var looking: DNSServiceRef?
        var queue: DispatchQueue?
        var records: [String: String] = [:]
        var addresses: Set<String> = []
        var port: UInt16 = 0
        let changed: () -> Void

        init(changed: @escaping () -> Void) { self.changed = changed }

        deinit { for service in [resolving, looking] { DNSServiceRefDeallocate(service) } }

        static func from(_ this: UnsafeMutableRawPointer?) -> Found { Unmanaged.fromOpaque(this!).takeUnretainedValue() }

        func look(for host: UnsafePointer<CChar>, on interface: UInt32) {
            DNSServiceRefDeallocate(looking)
            looking = nil
            addresses = []
            let both = DNSServiceProtocol(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6)
            let this = Unmanaged.passUnretained(self).toOpaque()
            let error = DNSServiceGetAddrInfo(&looking, 0, interface, both, host, { _, flags, _, error, _, address, _, this in
                let one = Found.from(this)
                guard error == kDNSServiceErr_NoError, let address, let text = Found.write(address) else { return }
                if flags & kDNSServiceFlagsAdd != 0 { one.addresses.insert(text) } else { one.addresses.remove(text) }
                if flags & kDNSServiceFlagsMoreComing == 0 { one.changed() }
            }, this)
            if error == kDNSServiceErr_NoError, let queue { DNSServiceSetDispatchQueue(looking, queue) }
        }

        /// With the interface after a `%` where it needs one.
        static func write(_ address: UnsafePointer<sockaddr>) -> String? {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(address.pointee.sa_len)
            guard getnameinfo(address, length, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            return String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        }

        /// Each as long as the byte before it says.
        static func read(_ bytes: UnsafeBufferPointer<UInt8>) -> [String: String] {
            var (records, rest) = ([String: String](), bytes[...])
            while let length = rest.popFirst() {
                let text = String(decoding: rest.prefix(Int(length)), as: UTF8.self)
                rest = rest.dropFirst(Int(length))
                guard let end = text.firstIndex(of: "=") else { continue }
                records[String(text[..<end])] = String(text[text.index(after: end)...])
            }
            return records
        }
    }
}
