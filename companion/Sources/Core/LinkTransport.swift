import Foundation
import Network

// The link's connections (docs/companion.md, How it talks to the Mac): TCP on the local network under TLS with a pre-shared key, carrying lines.
// Studio compiles this file too, beside LinkWire.swift. Everything here runs on the main queue.

enum LinkTransport {
    /// The identity a pairing connection names its key by. Each paired phone's key has an identity of its own (LinkKeys.newKeyID).
    static let pairingIdentity = "aethernx-pair-2"

    /// TLS 1.2 with pre-shared keys, as Network.framework offers it: both ends hold a key, and no certificate is involved. A listener may take
    /// several keys, each named by its identity, and a connection uses the one its identity names: the Mac's listener holds one key per paired
    /// phone, or the code's key alone while it shows a code (CompanionServer).
    static func parameters(keys: [(key: Data, identity: String)], loopbackOnly: Bool = false) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        for (key, identity) in keys {
            let keyData = key.withUnsafeBytes { DispatchData(bytes: $0) }
            let identityData = Data(identity.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
            sec_protocol_options_add_pre_shared_key(options, keyData as __DispatchData, identityData as __DispatchData)
        }
        // TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256 (RFC 7905), by its number: the key authenticates an ephemeral X25519 exchange, so a key
        // learned later does not open sessions recorded before (format 1's TLS_PSK_WITH_AES_128_GCM_SHA256 had no such exchange)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: 0xCCAC)!)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        // No resumed sessions: a resumed handshake proves the earlier session, not the key, so an end that connected once would get in again with
        // any key for as long as the listener lives. Either end's switch is enough; both ends set it.
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        if loopbackOnly { parameters.requiredInterfaceType = .loopback }   // the tests: this Mac alone, no Bonjour and no local network prompt
        return parameters
    }

    /// One key: a phone's connection, or a pairing.
    static func parameters(key: Data, identity: String, loopbackOnly: Bool = false) -> NWParameters {
        parameters(keys: [(key: key, identity: identity)], loopbackOnly: loopbackOnly)
    }

    /// Whether a connection that is ready negotiated the suite with the ephemeral exchange. A peer that offered only the older suite gets a
    /// connection Network.framework accepts (the suite list is a preference), and is closed by the caller.
    static func hasForwardSecrecy(_ connection: NWConnection) -> Bool {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return false }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(metadata.securityProtocolMetadata).rawValue == 0xCCAC
    }
}

/// A connection that speaks lines: what arrives is cut into lines, and a line goes out whole. It is started on the main queue, so its callbacks
/// come there, and it ends once: `onClose` says why and whether the connection had been ready (a handshake that fails never was).
final class LinkChannel: @unchecked Sendable {
    let connection: NWConnection
    var onReady: (() -> Void)?
    var onLine: ((String) -> Void)?
    var onClose: ((_ error: NWError?, _ wasReady: Bool) -> Void)?
    private(set) var isReady = false
    private(set) var isClosed = false
    private var buffer = LineBuffer()

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    /// The other end has said something on this connection.
    private var isHeard = false

    /// Starts the connection. One that is not ready after `timeout` seconds, or where the other end then says nothing for as long, is closed as timed out:
    /// each side's first word (the phone's `hello` or `pair`, the Mac's answer) comes at once.
    func start(timeout: TimeInterval) {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard !self.isReady, !self.isClosed else { return }
                guard LinkTransport.hasForwardSecrecy(self.connection) else {
                    self.finish(.tls(-9824))   // errSSLPeerHandshakeFail: an older peer, or one that left out the ephemeral exchange
                    return
                }
                self.isReady = true
                self.onReady?()
                self.receive()
                DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self, !self.isHeard else { return }
                    self.finish(.posix(.ETIMEDOUT))
                }
            case .failed(let error), .waiting(let error):
                self.finish(error)   // no waiting for a better network here: the owner tries again
            case .cancelled:
                self.finish(nil)
            default:
                break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, !self.isReady else { return }
            self.finish(.posix(.ETIMEDOUT))
        }
    }

    func send(_ line: String, then done: (() -> Void)? = nil) {
        guard !isClosed else { return }
        connection.send(content: Data((line + "\n").utf8), completion: .contentProcessed { [weak self] error in
            if let error { self?.finish(error) }
            done?()
        })
    }

    func send(_ line: LinkLine, then done: (() -> Void)? = nil) {
        send(line.encoded(), then: done)
    }

    func close() {
        finish(nil)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data, !data.isEmpty {
                self.isHeard = true
                guard let lines = self.buffer.append(data) else {
                    self.finish(.posix(.EMSGSIZE))
                    return
                }
                for line in lines where !self.isClosed { self.onLine?(line) }
            }
            if self.isClosed { return }
            if isComplete || error != nil { self.finish(error) } else { self.receive() }
        }
    }

    private func finish(_ error: NWError?) {
        guard !isClosed else { return }
        isClosed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        let closed = onClose, wasReady = isReady
        onReady = nil
        onLine = nil
        onClose = nil
        closed?(error, wasReady)
    }
}
