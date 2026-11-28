import SwiftUI
import AppKit

// MARK: - The app's mark

/// The logo: three flat-top hexagons touching edge to edge, each a different
/// orange, kept apart by a thin seam of whatever is behind them.
///
/// `.bare` is the mark alone, cropped close, for a header. `.tile` puts it on
/// the near-black rounded square of the app icon.
struct AppMark: View {
    enum Variant { case bare, tile }

    var size: CGFloat = 28
    var variant: Variant = .bare

    static let ground = Color(hex: 0x050505)
    /// The icon tile's corner radius as a share of its side (185 of 824).
    static let tileCorner: CGFloat = 185.0 / 824.0

    /// Centres and colours on the design's 100 × 100 box. Neighbours sit one
    /// full hexagon (circumradius 17) apart.
    private static let hexagons: [(CGPoint, UInt32)] = [
        (CGPoint(x: 33, y: 50), 0xF2560B),
        (CGPoint(x: 58.5, y: 35.28), 0xC24209),
        (CGPoint(x: 58.5, y: 64.72), 0x8F3007),
    ]
    /// Each hexagon is drawn a little smaller than its cell; the difference is
    /// the seam (2.2 units between two neighbours).
    private static let radius: CGFloat = 15.73
    /// The part of the box the bare mark shows.
    private static let bareBox = CGRect(x: 9.75, y: 14, width: 72, height: 72)
    /// The part the tile shows: centred on the cluster like the bare box, and
    /// sized so the hexagons span about two thirds of the tile.
    private static let tileBox = CGRect(x: 3.75, y: 8, width: 84, height: 84)

    var body: some View {
        Canvas { context, canvas in
            let box = variant == .tile ? Self.tileBox : Self.bareBox
            let k = canvas.width / box.width
            for (centre, hex) in Self.hexagons {
                var path = Path()
                for i in 0..<6 {
                    let a = CGFloat(i) * .pi / 3
                    let p = CGPoint(x: (centre.x + Self.radius * cos(a) - box.minX) * k,
                                    y: (centre.y + Self.radius * sin(a) - box.minY) * k)
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                path.closeSubpath()
                context.fill(path, with: .color(Color(hex: hex)))
            }
        }
        .frame(width: size, height: size)
        .background(variant == .tile ? Self.ground : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: variant == .tile ? size * Self.tileCorner : 0,
                                    style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - `--render-icon <path>`

/// `AgentMonitor --render-icon <path>` writes the 1024 × 1024 app icon that
/// `build.sh` turns into the .icns, and exits. Like snapshot mode it is
/// decided in `Main.main` before the app delegate exists and constructs
/// nothing; the only file it touches is `<path>`.
@MainActor
enum IconRender {
    /// A Dock icon's tile is 824 of the 1024 canvas, clear around it.
    static let canvas: CGFloat = 1024
    static let tile: CGFloat = 824

    nonisolated static func request(in arguments: [String]) -> (requested: Bool, path: String?) {
        guard let i = arguments.firstIndex(of: "--render-icon") else { return (false, nil) }
        return (true, i + 1 < arguments.count ? arguments[i + 1] : nil)
    }

    static func run(path: String?) -> Int32 {
        guard let path, !path.isEmpty else {
            FileHandle.standardError.write(Data("usage: AgentMonitor --render-icon <path>\n".utf8))
            return 2
        }
        NSApplication.shared.setActivationPolicy(.prohibited)

        let renderer = ImageRenderer(content: AppMark(size: tile, variant: .tile)
            .frame(width: canvas, height: canvas))
        renderer.scale = 1
        guard let cg = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("failed to render the icon\n".utf8))
            return 1
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print(path)
            return 0
        } catch {
            FileHandle.standardError.write(Data("cannot write \(path): \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}

// MARK: - Snapshot-only view

/// The mark at the sizes it is used at: bare at 16, 32, 64 and 256, on its
/// tile at 64 and 256.
struct AppMarkStrip: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            ForEach([16, 32, 64, 256], id: \.self) { size in
                sample(AppMark(size: CGFloat(size)), "bare \(size)")
            }
            ForEach([64, 256], id: \.self) { size in
                sample(AppMark(size: CGFloat(size), variant: .tile), "tile \(size)")
            }
        }
        .padding(24)
        .background(Theme.ground)
    }

    private func sample(_ mark: AppMark, _ label: String) -> some View {
        VStack(spacing: 8) {
            mark
            MetaText(label)
        }
    }
}
