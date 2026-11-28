import SwiftUI
import CoreImage.CIFilterBuiltins

// MARK: - Avatar

struct Avatar: View {
    let name: String
    let key: Data?
    var size: CGFloat = 44

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let s = parts.compactMap { $0.first.map(String.init) }.joined()
        return s.isEmpty ? "?" : s.uppercased()
    }

    private var hue: Double {
        guard let key, let b = key.first else { return 0.47 }
        return Double(b) / 255.0
    }

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.35, brightness: 0.92), Color(hue: hue, saturation: 0.55, brightness: 0.72)], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

struct GroupAvatar: View {
    let members: [ContactCard]
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Circle().fill(Color(.systemGray5))
            Image(systemName: "person.3.fill")
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - App glyph (matches the app icon)

struct AppGlyph: View {
    var size: CGFloat = 80

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(colors: [Color("BrandTop"), Color("BrandBottom")], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay {
                MeshBubble()
                    .fill(.white)
                    .frame(width: size * 0.6, height: size * 0.56)
                    .offset(y: -size * 0.01)
            }
            .shadow(color: .black.opacity(0.12), radius: size * 0.08, y: size * 0.04)
            .accessibilityHidden(true)
    }
}

/// A speech bubble with three connected nodes cut out of it.
struct MeshBubble: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        let body = CGRect(x: rect.minX, y: rect.minY, width: w, height: h * 0.84)
        p.addRoundedRect(in: body, cornerSize: CGSize(width: w * 0.3, height: w * 0.3), style: .continuous)
        var tail = Path()
        tail.move(to: CGPoint(x: rect.minX + w * 0.22, y: body.maxY - h * 0.08))
        tail.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.08, y: rect.maxY), control: CGPoint(x: rect.minX + w * 0.2, y: rect.maxY - h * 0.04))
        tail.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.44, y: body.maxY - h * 0.02), control: CGPoint(x: rect.minX + w * 0.3, y: rect.maxY - h * 0.02))
        tail.closeSubpath()
        p.addPath(tail)

        // Cut-outs: three nodes and their links (even-odd fill)
        let nodes = [CGPoint(x: rect.minX + w * 0.3, y: rect.minY + h * 0.52), CGPoint(x: rect.minX + w * 0.5, y: rect.minY + h * 0.25), CGPoint(x: rect.minX + w * 0.7, y: rect.minY + h * 0.52)]
        let r = w * 0.085
        var holes = Path()
        for n in nodes { holes.addEllipse(in: CGRect(x: n.x - r, y: n.y - r, width: r * 2, height: r * 2)) }
        let link = holes.strokedPath(StrokeStyle(lineWidth: 0))
        _ = link
        var lines = Path()
        lines.move(to: nodes[0]); lines.addLine(to: nodes[1]); lines.addLine(to: nodes[2]); lines.addLine(to: nodes[0])
        let stroked = lines.strokedPath(StrokeStyle(lineWidth: w * 0.045, lineCap: .round, lineJoin: .round))
        return p.subtracting(holes.union(stroked))
    }
}

// MARK: - QR code

struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = QRCodeView.make(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .accessibilityLabel(Text("QR code"))
        } else {
            Color.clear
        }
    }

    static func make(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Mesh status

struct MeshStatusLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.nearbyCount > 0 ? Color.green : Color(.systemGray3))
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        switch model.nearbyCount {
        case 0: return String(localized: "Looking for devices nearby…")
        case 1: return String(localized: "Connected to 1 device nearby")
        default: return String(localized: "Connected to \(model.nearbyCount) devices nearby")
        }
    }
}

struct PulseView: View {
    var active: Bool
    @State private var animate = false

    var body: some View {
        ZStack {
            ForEach(0..<3) { i in
                Circle()
                    .stroke(Color.brand.opacity(active ? 0.35 : 0.15), lineWidth: 1.5)
                    .scaleEffect(animate ? 1 : 0.35)
                    .opacity(animate ? 0 : 1)
                    .animation(.easeOut(duration: 2.6).repeatForever(autoreverses: false).delay(Double(i) * 0.85), value: animate)
            }
            Circle()
                .fill(Color.brand.gradient)
                .frame(width: 76, height: 76)
                .overlay {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .shadow(color: Color.brand.opacity(0.35), radius: 16, y: 6)
        }
        .onAppear { animate = true }
        .accessibilityHidden(true)
    }
}

// MARK: - Feature row (onboarding / explainers)

struct FeatureRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    var tint: Color = .brand

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Helpers

extension Date {
    var chatListStamp: String {
        let cal = Calendar.current
        if cal.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(self) { return String(localized: "Yesterday") }
        if let days = cal.dateComponents([.day], from: self, to: Date()).day, days < 7 {
            return formatted(.dateTime.weekday(.wide))
        }
        return formatted(date: .numeric, time: .omitted)
    }
}

struct PrimaryButton: View {
    let title: LocalizedStringKey
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(disabled)
    }
}

extension Color {
    /// Voce green (Assets: AccentColor).
    static let brand = Color("AccentColor")
}
