import SwiftUI
import Network
import Observation
import CryptoKit
import VisionKit
import Vision
import AVFoundation

@MainActor @Observable
final class TVSender {
    var destinations: [String: NWEndpoint] = [:]
    var message = ""
    var sending = false
    private var browser: NWBrowser?
    private var connection: NWConnection?

    func discover() {
        let search = NWBrowser(for: .bonjour(type: "_ptsecure._tcp", domain: nil), using: .tcp)
        search.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor [weak self] in
                var found: [String: NWEndpoint] = [:]
                for result in results {
                    if case let .service(name, _, _, _) = result.endpoint, name.hasPrefix("Tube-") {
                        found[name] = result.endpoint
                    }
                }
                self?.destinations = found
            }
        }
        browser = search
        search.start(queue: .main)
    }

    func send(pairing: String, videos: [FeedVideo]) {
        let fields = pairing.components(separatedBy: ":")
        guard !sending, fields.count == 3, fields[0] == "pt1",
              let key = Data(base64Encoded: fields[2]), key.count == 32,
              let endpoint = destinations["Tube-" + fields[1]] else {
            message = String(localized: "TV not found. Check Wi-Fi and scan the current code again.")
            return
        }
        let rows = videos.prefix(100).map { ["id": $0.id, "title": $0.title, "channelTitle": $0.channelTitle] }
        guard let plain = try? JSONEncoder().encode(rows), plain.count <= 150000,
              let data = try? AES.GCM.seal(plain, using: SymmetricKey(data: key), authenticating: Data(fields[1].utf8)).combined else {
            message = String(localized: "List too large to send.")
            return
        }
        sending = true
        let client = NWConnection(to: endpoint, using: .tcp)
        connection = client
        client.start(queue: .main)
        client.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, self.connection === client else { return }
                self.message = error == nil ? String(localized: "Check the TV to accept your list.") : error?.localizedDescription ?? ""
                self.sending = false
                self.connection = nil
            }
        })
        Task {
            try? await Task.sleep(for: .seconds(12))
            if connection === client {
                client.cancel()
                connection = nil
                sending = false
                message = String(localized: "Connection timed out. Try again.")
            }
        }
    }

    func stop() {
        browser?.cancel()
        connection?.cancel()
    }
}

struct TVSharing: View {
    let videos: [FeedVideo]
    @State private var sender = TVSender()
    @State private var scanning = false

    var body: some View {
        List {
            Section {
                Text("Choose Receive in ChannelNest TV on the same Wi-Fi network. Scan the pairing code on your own TV to send your list.")
                Text("Up to 100 titles, channel names and video IDs are encrypted for this transfer. YouTube handles playback outside ChannelNest’s limits.")
                    .font(.footnote).foregroundStyle(.secondary)
                if videos.isEmpty { Text("Add videos to Watch Later first.") }
                else if sender.destinations.isEmpty { ProgressView("Looking for TVs…") }
                else {
                    Button("Scan TV code and send") {
                        Task {
                            guard DataScannerViewController.isSupported,
                                  await AVCaptureDevice.requestAccess(for: .video),
                                  DataScannerViewController.isAvailable else {
                                sender.message = String(localized: "A supported camera and camera permission are required to pair.")
                                return
                            }
                            scanning = true
                        }
                    }.disabled(sender.sending)
                }
                if !sender.message.isEmpty { Text(sender.message) }
            }
        }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                PairingScanner { value in
                    scanning = false
                    if let value { sender.send(pairing: value, videos: videos) }
                    else { sender.message = String(localized: "The camera couldn’t start.") }
                }.toolbar { Button("Cancel") { scanning = false } }
            }
        }
        .navigationTitle("Apple TV").onAppear { sender.discover() }.onDisappear { sender.stop() }
    }
}

private struct PairingScanner: UIViewControllerRepresentable {
    let finish: (String?) -> Void

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var finish: ((String?) -> Void)?
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in addedItems {
                guard let payload = barcode.payloadStringValue, payload.hasPrefix("pt1:") else { continue }
                dataScanner.stopScanning()
                finish?(payload)
                finish = nil
                break
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        context.coordinator.finish = finish
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() } catch { finish(nil) }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}
}
