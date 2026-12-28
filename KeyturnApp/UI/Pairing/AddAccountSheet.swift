import AVFoundation
import SwiftUI

private enum AddAccountPane: Equatable {
    case tileList
    case scanQr
    case pasteCode
    case manualEntry
    case discoverNetwork
}

private struct DiscoveredNode: Identifiable {
    var id: String { url }
    let label: String
    let url: String
}

#if DEBUG
private let discoveryCandidates: [DiscoveredNode] = [
    DiscoveredNode(label: "Keyturn NodeSim (Tailscale)", url: "https://ubuntu-dev.seagull-fahrenheit.ts.net"),
    DiscoveredNode(label: "Keyturn NodeSim (Tailscale IP)", url: "http://100.108.40.3:8090"),
    DiscoveredNode(label: "Local Keyturn Switchboard", url: "http://100.114.84.122:8080"),
]
#else
private let discoveryCandidates: [DiscoveredNode] = []
#endif

/// Headerless sharp-cornered Windows Mobile Metro scan modal matching Android's AddAccountDialog.kt.
public struct AddAccountSheet: View {
    let onDismiss: () -> Void
    let onSubmitPayload: (String) -> Void
    let onSubmitManual: (String, String, String) -> Void
    let onWatchRepo: () -> Void

    @State private var currentPane: AddAccountPane = .tileList
    @State private var isForward = true

    public var body: some View {
        ZStack {
            Color.black.opacity(0.68)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(spacing: 0) {
                Group {
                    switch currentPane {
                    case .tileList:
                        tileListView
                    case .scanQr:
                        ScanQrPane(
                            onBack: { goBack() },
                            onScanned: { onSubmitPayload($0) }
                        )
                    case .pasteCode:
                        PasteCodePane(
                            onBack: { goBack() },
                            onSubmit: { onSubmitPayload($0) }
                        )
                    case .manualEntry:
                        ManualEntryPane(
                            onBack: { goBack() },
                            onSubmit: { i, l, s in onSubmitManual(i, l, s) }
                        )
                    case .discoverNetwork:
                        DiscoverNetworkPane(
                            onBack: { goBack() },
                            onConnect: { onSubmitPayload($0) }
                        )
                    }
                }
                .transition(
                    .asymmetric(
                        insertion: .move(edge: isForward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: isForward ? .leading : .trailing).combined(with: .opacity)
                    )
                )
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(ZunePalette.surface)
            .overlay(Rectangle().stroke(ZunePalette.hairline, lineWidth: 1))
            .clipped()
            .padding(.horizontal, 20)
        }
    }

    private func navigate(to pane: AddAccountPane) {
        isForward = true
        withAnimation(.easeInOut(duration: 0.25)) {
            currentPane = pane
        }
    }

    private func goBack() {
        isForward = false
        withAnimation(.easeInOut(duration: 0.25)) {
            currentPane = .tileList
        }
    }

    private var tileListView: some View {
        VStack(spacing: 12) {
            MetroTileRow(
                symbol: "qrcode.viewfinder",
                tileColor: ZunePalette.magenta,
                title: "Scan QR Code",
                subtitle: "Use camera to scan otpauth or pairing QR",
                action: { navigate(to: .scanQr) }
            )
            MetroTileRow(
                symbol: "doc.on.clipboard",
                tileColor: ZunePalette.orange,
                title: "Paste Code",
                subtitle: "otpauth://, keyturn://, or node JSON",
                action: { navigate(to: .pasteCode) }
            )
            MetroTileRow(
                symbol: "keyboard",
                tileColor: ZunePalette.cobalt,
                title: "Enter Code Manually",
                subtitle: "Type service name and Base32 setup key",
                action: { navigate(to: .manualEntry) }
            )
            MetroTileRow(
                symbol: "dot.radiowaves.left.and.right",
                tileColor: ZunePalette.allowGreen,
                title: "Discover on Network",
                subtitle: "Find Keyturn servers on LAN or Tailscale",
                action: { navigate(to: .discoverNetwork) }
            )
            MetroTileRow(
                symbol: "shippingbox",
                tileColor: ZunePalette.magenta.opacity(0.85),
                title: "Watch Repo (SBOM)",
                subtitle: "Follow GitHub release SBOM semver diffs",
                action: onWatchRepo
            )
        }
    }
}

private struct MetroTileRow: View {
    let symbol: String
    let tileColor: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                ZStack {
                    Rectangle()
                        .fill(tileColor)
                        .frame(width: 54, height: 54)
                    Image(systemName: symbol)
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(Color.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(ZunePalette.inkPrimary)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(ZunePalette.inkMuted)
                }
                Spacer()
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tile_\(title)")
    }
}

private struct MetroSubPaneHeader: View {
    let title: String
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 17))
                        .foregroundStyle(ZunePalette.inkPrimary)
                    Text(title.lowercased())
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(ZunePalette.inkPrimary)
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("modal_back")

            Rectangle()
                .fill(ZunePalette.hairline)
                .frame(height: 1)
        }
        .padding(.bottom, 14)
    }
}

private enum CameraAuthState {
    case checking
    case authorized
    case denied
    case unavailable
}

private struct ScanQrPane: View {
    let onBack: () -> Void
    let onScanned: (String) -> Void

    @State private var authState: CameraAuthState = .checking
    @State private var cameraError: String? = nil

    var body: some View {
        VStack(spacing: 12) {
            MetroSubPaneHeader(title: "Scan QR Code", onBack: onBack)

            ZStack {
                ZunePalette.black

                switch authState {
                case .authorized:
                    QrCameraScannerView(
                        onScanned: onScanned,
                        onError: { cameraError = $0 }
                    )
                case .checking:
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(ZunePalette.magenta)
                        Text("Starting camera...")
                            .font(.system(size: 13))
                            .foregroundStyle(ZunePalette.inkMuted)
                    }
                case .denied:
                    VStack(spacing: 10) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(ZunePalette.inkMuted)
                        Text("Camera access is disabled")
                            .font(.system(size: 14))
                            .foregroundStyle(ZunePalette.inkPrimary)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.magenta, foreground: ZunePalette.inkPrimary))
                        .padding(.horizontal, 48)
                    }
                case .unavailable:
                    VStack(spacing: 8) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 36))
                            .foregroundStyle(ZunePalette.inkMuted)
                        Text("Camera unavailable in Simulator")
                            .font(.system(size: 13))
                            .foregroundStyle(ZunePalette.inkMuted)
                    }
                }

                if authState == .authorized || authState == .checking || authState == .unavailable {
                    CornerReticle()
                        .stroke(ZunePalette.magenta, lineWidth: 2.5)
                        .padding(28)
                }

                Rectangle().stroke(ZunePalette.hairline, lineWidth: 1)
            }
            .aspectRatio(1.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .clipped()

            if let cameraError {
                Text(cameraError)
                    .font(.system(size: 12))
                    .foregroundStyle(ZunePalette.denyRed)
                    .multilineTextAlignment(.center)
            } else {
                Text(footerText)
                    .font(.system(size: 12))
                    .foregroundStyle(ZunePalette.inkMuted)
                    .multilineTextAlignment(.center)
            }
        }
        .task {
            await resolveCameraAuthorization()
        }
    }

    private var footerText: String {
        switch authState {
        case .checking:
            return "Requesting camera access..."
        case .authorized:
            return "Point camera at an otpauth://, keyturn://, or server pairing QR."
        case .denied:
            return "Enable Camera access in Settings to scan QR codes."
        case .unavailable:
            return "Use Paste Code or Enter Code Manually in Simulator."
        }
    }

    private func resolveCameraAuthorization() async {
        #if targetEnvironment(simulator)
        authState = .unavailable
        #else
        if AVCaptureDevice.default(for: .video) == nil {
            authState = .unavailable
        } else {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                authState = .authorized
            case .notDetermined:
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                authState = granted ? .authorized : .denied
            case .denied, .restricted:
                authState = .denied
            @unknown default:
                authState = .denied
            }
        }
        #endif
    }
}

private struct CornerReticle: Shape {
    func path(in rect: CGRect) -> Path {
        let c: CGFloat = 24
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + c))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + c, y: rect.minY))

        p.move(to: CGPoint(x: rect.maxX - c, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + c))

        p.move(to: CGPoint(x: rect.minX, y: rect.maxY - c))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + c, y: rect.maxY))

        p.move(to: CGPoint(x: rect.maxX - c, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - c))
        return p
    }
}

private struct PasteCodePane: View {
    let onBack: () -> Void
    let onSubmit: (String) -> Void
    @State private var payload = ""

    var body: some View {
        VStack(spacing: 12) {
            MetroSubPaneHeader(title: "Paste Code", onBack: onBack)

            ZuneTextField(
                placeholder: "Paste otpauth://, keyturn://, or pairing JSON",
                text: $payload,
                identifier: "paste_payload_field"
            )

            HStack(spacing: 10) {
                Button("From clipboard") {
                    if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !text.isEmpty {
                        payload = text
                    }
                }
                .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.hairline, foreground: ZunePalette.inkPrimary))

                Button("Add") {
                    onSubmit(payload.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .disabled(payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.magenta))
                .accessibilityIdentifier("paste_add_button")
            }
        }
    }
}

private struct ManualEntryPane: View {
    let onBack: () -> Void
    let onSubmit: (String, String, String) -> Void
    @State private var issuer = ""
    @State private var label = ""
    @State private var secret = ""

    var body: some View {
        VStack(spacing: 10) {
            MetroSubPaneHeader(title: "Enter Code Manually", onBack: onBack)

            ZuneTextField(placeholder: "Service name", text: $issuer, identifier: "manual_issuer_field")
            ZuneTextField(placeholder: "Account label", text: $label, identifier: "manual_label_field")
            ZuneTextField(placeholder: "Base32 setup key", text: $secret, identifier: "manual_secret_field")

            Button("Add") {
                onSubmit(issuer, label, secret)
            }
            .disabled(secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.magenta))
            .padding(.top, 2)
        }
    }
}

private struct DiscoverNetworkPane: View {
    let onBack: () -> Void
    let onConnect: (String) -> Void
    @State private var scanning = true
    @State private var discovered: [DiscoveredNode] = []
    @State private var scanNonce = 0
    @State private var customUrl = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MetroSubPaneHeader(title: "Discover on Network", onBack: onBack)

            if scanning {
                HStack(spacing: 12) {
                    ProgressView()
                        .tint(ZunePalette.allowGreen)
                    Text("Scanning local & Tailscale nodes...")
                        .font(.system(size: 14))
                        .foregroundStyle(ZunePalette.inkMuted)
                }
                .padding(.vertical, 6)
            } else if discovered.isEmpty {
                Text("No reachable Keyturn nodes found automatically.")
                    .font(.system(size: 13))
                    .foregroundStyle(ZunePalette.inkMuted)
            } else {
                VStack(spacing: 8) {
                    ForEach(discovered) { node in
                        Button {
                            onConnect(node.url)
                        } label: {
                            HStack(spacing: 12) {
                                Rectangle().fill(ZunePalette.allowGreen).frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(node.label)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(ZunePalette.inkPrimary)
                                    Text(node.url)
                                        .font(.system(size: 12))
                                        .foregroundStyle(ZunePalette.inkMuted)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(ZunePalette.black)
                            .overlay(Rectangle().stroke(ZunePalette.hairline, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ZuneTextField(
                placeholder: "Server URL (http:// or https://)",
                text: $customUrl,
                identifier: "discover_url_field"
            )

            HStack(spacing: 10) {
                Button("Rescan") {
                    scanNonce += 1
                }
                .disabled(scanning)
                .buttonStyle(ZuneOutlineButtonStyle(borderColor: ZunePalette.hairline, foreground: ZunePalette.inkPrimary))

                Button("Connect") {
                    onConnect(customUrl.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .disabled(!(customUrl.hasPrefix("http://") || customUrl.hasPrefix("https://")))
                .buttonStyle(ZuneSolidButtonStyle(background: ZunePalette.allowGreen))
            }
        }
        .task(id: scanNonce) {
            scanning = true
            discovered = await probeNodes()
            scanning = false
        }
    }

    private func probeNodes() async -> [DiscoveredNode] {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.2
        config.timeoutIntervalForResource = 1.5
        let session = URLSession(configuration: config)

        var found = [DiscoveredNode]()
        for node in discoveryCandidates {
            guard let url = URL(string: "\(node.url)/healthz") else { continue }
            if let (_, resp) = try? await session.data(from: url),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                found.append(node)
            }
        }
        return found
    }
}

private struct ZuneTextField: View {
    let placeholder: String
    @Binding var text: String
    let identifier: String

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(ZunePalette.inkMuted))
            .font(.system(size: 14))
            .foregroundStyle(ZunePalette.inkPrimary)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(ZunePalette.black)
            .overlay(Rectangle().stroke(ZunePalette.hairline, lineWidth: 1))
            .accessibilityIdentifier(identifier)
    }
}
