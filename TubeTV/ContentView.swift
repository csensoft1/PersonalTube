import SwiftUI
import Network
import Observation
import CryptoKit
import CoreImage.CIFilterBuiltins

struct TVVideo: Codable, Identifiable {
    let id: String
    let title: String
    let channelTitle: String
}

@MainActor @Observable
final class Receiver {
    private(set) var code = ""
    private var key: SymmetricKey?
    private(set) var qr: UIImage?
    var pending: [TVVideo] = []
    var error = false
    private var listener: NWListener?
    private var connection: NWConnection?

    func start() {
        stop()
        do {
            code = String(Int.random(in: 100000...999999))
            let secret = SymmetricKey(size: .bits256)
            key = secret
            let payload = secret.withUnsafeBytes { Data($0).base64EncodedString() }
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data("pt1:\(code):\(payload)".utf8)
            guard let output = filter.outputImage else { throw CocoaError(.coderInvalidValue) }
            let image = output.transformed(by: .init(scaleX: 10, y: 10))
            guard let cg = CIContext().createCGImage(image, from: image.extent) else { throw CocoaError(.coderInvalidValue) }
            qr = UIImage(cgImage: cg)
            let server = try NWListener(using: .tcp)
            server.service = NWListener.Service(name: "Tube-" + code, type: "_ptsecure._tcp")
            server.newConnectionHandler = { [weak self] client in
                Task { @MainActor [weak self] in
                    guard let self, self.listener === server, self.connection == nil else { client.cancel(); return }
                    self.connection = client
                    client.start(queue: .main)
                    self.receive(client, data: Data())
                    Task {
                        try? await Task.sleep(for: .seconds(12))
                        if self.connection === client { client.cancel(); self.connection = nil }
                    }
                }
            }
            server.stateUpdateHandler = { [weak self] state in
                if case .failed = state { Task { @MainActor [weak self] in self?.error = true } }
            }
            listener = server
            server.start(queue: .main)
        } catch { self.error = true }
    }

    private func receive(_ client: NWConnection, data: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, done, error in
            Task { @MainActor [weak self] in
                guard let self, self.connection === client else { return }
                let bytes = data + (chunk ?? Data())
                if error == nil && bytes.count <= 150028 {
                    if !done { self.receive(client, data: bytes); return }
                    if let key = self.key,
                       let box = try? AES.GCM.SealedBox(combined: bytes),
                       let plain = try? AES.GCM.open(box, using: key, authenticating: Data(self.code.utf8)),
                       let rows = try? JSONDecoder().decode([TVVideo].self, from: plain) {
                        var seen = Set<String>()
                        self.pending = rows.prefix(100).filter {
                            $0.id.wholeMatch(of: /[a-zA-Z0-9_-]{11}/) != nil && seen.insert($0.id).inserted
                        }
                    }
                }
                if self.pending.isEmpty { self.error = true }
                self.stop()
            }
        }
    }

    func stop() {
        qr = nil
        key = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        connection?.cancel()
        connection = nil
    }
}

struct ContentView: View {
    @State private var receiver = Receiver()
    @State private var receiving = false
    @State private var videos: [TVVideo] = []
    @State private var unavailable = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Text("Watch Later").font(.largeTitle.bold())
                Text("Playback opens YouTube. ChannelNest limits and filters do not apply there.").font(.caption)
                if receiving {
                    Text("Scan with ChannelNest · TV \(receiver.code)").font(.title2)
                    if let qr = receiver.qr {
                        Image(uiImage: qr).resizable().interpolation(.none)
                            .frame(width: 340, height: 340).padding(36).background(.white)
                    }
                    Button("Cancel") { receiving = false; receiver.stop() }
                } else {
                    Button("Receive from ChannelNest") { receiving = true; receiver.start() }
                }
                if !videos.isEmpty && !receiving {
                    List(videos) { video in
                        Button {
                            guard let url = URL(string: "youtube://watch?v=" + video.id) else { return }
                            openURL(url) { accepted in unavailable = !accepted }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(video.title)
                                Text(video.channelTitle).font(.caption)
                            }
                        }
                    }
                    Button("Clear list") { videos = [] }
                }
            }
            .onDisappear { receiver.stop() }
            .alert("Replace the list with received videos?", isPresented: Binding(get: { !receiver.pending.isEmpty }, set: { _ in })) {
                Button("Accept") { videos = receiver.pending; receiver.pending = []; receiving = false }
                Button("Discard", role: .cancel) { receiver.pending = []; receiving = false }
            }
            .alert("YouTube couldn’t open this link.", isPresented: $unavailable) {}
            .alert("Pairing failed. Check network access and scan a new code.", isPresented: $receiver.error) {
                Button("OK") { receiving = false; receiver.stop() }
            }
        }
    }
}
