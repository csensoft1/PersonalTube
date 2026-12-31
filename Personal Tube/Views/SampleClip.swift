import SwiftUI

struct SampleClip: View {
    let video: FeedVideo
    let speed: Double
    let onTick: (Int) -> Void
    let onEnd: () -> Void
    @State private var position: Double
    @State private var paused = false

    init(video: FeedVideo, start: Int, speed: Double, onTick: @escaping (Int) -> Void, onEnd: @escaping () -> Void) {
        self.video = video
        self.speed = speed
        self.onTick = onTick
        self.onEnd = onEnd
        _position = State(initialValue: Double(start))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            SampleArtwork(video: video, time: position)
            HStack {
                Button(paused ? "Play" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                    paused.toggle()
                }.labelStyle(.iconOnly)
                Slider(value: $position, in: 0...Double(video.duration ?? 1))
                Text(video.durationLabel).font(.caption.monospacedDigit())
            }.foregroundStyle(.white).padding(10).background(.black.opacity(0.55))
        }
        .task(id: paused) {
            guard !paused else { return }
            var ticks = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                position += speed / 20
                ticks += 1
                if position >= Double(video.duration ?? 1) { onEnd(); return }
                if ticks % 20 == 0 { onTick(Int(position)) }
            }
        }
    }
}

struct SampleArtwork: View {
    let video: FeedVideo
    let time: Double

    var body: some View {
        Canvas { context, size in
            let index = Int(video.id.dropFirst(4)) ?? 0
            let w = size.width
            let h = size.height
            let center = CGPoint(x: w * 0.5, y: h * 0.5)
            let colors: [Color] = [.orange, .pink, .mint, .cyan, .indigo, .yellow, .purple, .orange, .pink]
            let hue = colors[index % colors.count]
            let dark = Color(red: 0.035, green: 0.055, blue: 0.17)
            let sky = index % 3 == 1
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: sky ? [dark, hue, .yellow] : [dark, hue.opacity(0.45), dark]),
                startPoint: .zero, endPoint: CGPoint(x: sky ? 0 : w, y: h)))
            func dot(_ x: Double, _ y: Double, _ r: Double) -> Path {
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
            if sky {
                context.fill(dot(w * 0.68, h * (0.4 + sin(time / 10) * 0.18), h * 0.15), with: .color(.yellow))
                for layer in 0..<4 {
                    var ridge = Path()
                    ridge.move(to: CGPoint(x: 0, y: h))
                    for step in 0...100 {
                        let x = Double(step) / 100
                        let offset = Double(layer) + time * 0.04
                        let base = 0.53 + 0.105 * Double(layer)
                        let wave = 0.095 * sin(8 * x + offset) + 0.04 * cos(19 * x + offset * 3)
                        ridge.addLine(to: CGPoint(x: w * x, y: h * (base + wave)))
                    }
                    ridge.addLine(to: CGPoint(x: w, y: h))
                    context.fill(ridge, with: .color(dark.opacity(0.42 + Double(layer) * 0.16)))
                }
            } else if index % 3 == 0 {
                for i in 1...90 {
                    let x = Double(i * 139 % 97) / 97
                    let y = Double(i * 31 % 89) / 89
                    context.fill(dot(w * x, h * y, h * 0.005), with: .color(.white.opacity(0.68)))
                }
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: .degrees(-24 + 6 * sin(time / 6)))
                let radius = h * 0.29
                let ring = CGRect(x: -h * 0.55, y: -h * 0.115, width: h * 1.1, height: h * 0.23)
                context.stroke(Path(ellipseIn: ring), with: .color(hue), lineWidth: h * 0.036)
                context.fill(dot(0, 0, radius), with: .radialGradient(Gradient(colors: [.white, hue, dark]), center: CGPoint(x: -h * 0.13, y: -h * 0.14), startRadius: 0, endRadius: h * 0.46))
                context.clip(to: Path(CGRect(x: -w, y: 0, width: 2 * w, height: h)))
                context.stroke(Path(ellipseIn: ring), with: .color(hue), lineWidth: h * 0.036)
            } else {
                for i in 1...180 {
                    let angle = Double(i) * (2.4 + 0.001 * Double(index)) + time * 0.3
                    let radius = sqrt(Double(i)) * h * 0.037
                    let x = center.x + cos(angle) * radius
                    let y = center.y + sin(angle) * radius
                    context.fill(dot(x, y, h * 0.018), with: .color(i % 3 == 0 ? .white : hue))
                }
            }
        }.background(Color.black).accessibilityLabel(video.title)
    }
}
