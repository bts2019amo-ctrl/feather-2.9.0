import AVFoundation
import CoreData
import SwiftUI
import UIKit

struct InstallerHomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var background = InstallerBackgroundPlayer()
    @State private var activeSheet: InstallerSheet?

    @FetchRequest(
        entity: Signed.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
        animation: .snappy
    ) private var signedApps: FetchedResults<Signed>

    var body: some View {
        ZStack {
            InstallerVideoLayer(player: background.player)
                .ignoresSafeArea()

            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.07, green: 0.035, blue: 0.11).opacity(0.43), location: 0),
                    .init(color: Color(red: 0.12, green: 0.045, blue: 0.17).opacity(0.39), location: 0.48),
                    .init(color: Color(red: 0.055, green: 0.025, blue: 0.09).opacity(0.68), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer(minLength: 24)

                VStack(spacing: 15) {
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: 108, height: 108)
                            .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.90, green: 0.26, blue: 0.74), Color(red: 0.52, green: 0.24, blue: 0.89)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 54, height: 54)
                            .shadow(color: .purple.opacity(0.4), radius: 16, y: 6)
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    Text("Lopfinder")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)

                    Text("Assinador e instalador de IPA")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                }

                Spacer(minLength: 30)

                Label("Toque em Instalar para selecionar arquivos", systemImage: "info.circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 17)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 24)

                Button {
                    activeSheet = .configure
                } label: {
                    HStack(spacing: 13) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 24, weight: .semibold))
                        Text("Instalar")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.system(size: 17, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 70)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.78, green: 0.24, blue: 0.67).opacity(0.94), Color(red: 0.48, green: 0.23, blue: 0.82).opacity(0.96)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 28, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(.white.opacity(0.28), lineWidth: 1)
                    )
                    .shadow(color: .purple.opacity(0.32), radius: 22, y: 9)
                }
                .buttonStyle(.plain)
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 26)
            .padding(.top, 8)
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .onAppear { background.play() }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                background.play()
            } else {
                background.pause()
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .configure:
                InstallerConfigureView()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(.dark)
                    .modifier(ClearConfigureSheetBackground())
            case .install(let app):
                InstallPreviewView(app: app.base)
                    .presentationDetents([.height(200)])
                    .presentationDragIndicator(.visible)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("Feather.installApp"))) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                guard let latest = signedApps.first else { return }
                activeSheet = .install(AnyApp(base: latest))
            }
        }
    }
}

private struct ClearConfigureSheetBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(.clear)
        } else {
            content.background(ClearConfigureSheetBridge().allowsHitTesting(false))
        }
    }
}

private struct ClearConfigureSheetBridge: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        DispatchQueue.main.async { Self.clearAncestors(of: view) }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        uiView.backgroundColor = .clear
        uiView.isOpaque = false
        DispatchQueue.main.async { Self.clearAncestors(of: uiView) }
    }

    private static func clearAncestors(of view: UIView) {
        var ancestor = view.superview
        for _ in 0..<8 {
            guard let current = ancestor else { break }
            current.backgroundColor = .clear
            current.isOpaque = false
            ancestor = current.superview
        }
    }
}

private enum InstallerSheet: Identifiable {
    case configure
    case install(AnyApp)

    var id: String {
        switch self {
        case .configure:
            return "configure"
        case .install(let app):
            return "install-\(app.id)"
        }
    }
}

private final class InstallerBackgroundPlayer: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init() {
        guard let url = Bundle.main.url(forResource: "InstallerBackground", withExtension: "mp4") else { return }
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        player.isMuted = true
        player.actionAtItemEnd = .none
    }

    func play() { player.play() }
    func pause() { player.pause() }
}

private struct InstallerVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> InstallerPlayerLayerView {
        let view = InstallerPlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: InstallerPlayerLayerView, context: Context) {
        uiView.playerLayer.player = player
    }
}

private final class InstallerPlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
