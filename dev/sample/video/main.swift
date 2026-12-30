// Draws the sample meeting's video.mp4 from timeline.json and the finished audio: everyone's tile, a ring around
// whoever is speaking, and the screens they share.
//
//     video TIMELINE AUDIO VIDEO            the whole video
//     video TIMELINE AUDIO FOLDER 12.5 90   only pictures of these seconds, for looking at
import AppKit
import AVFoundation

struct Spoken: Codable { let who: String, start, end: Int, text: String }
struct Shared: Codable { let at: Int, by, picture: String }
struct Timeline: Codable { let title: String, duration: Int, people: [String: String], lines: [Spoken], shared: [Shared] }

/// How a person looks. Someone without `hair` has their camera off.
struct Look { let accent, wall, skin, shirt: Int, hair: Int?, style: Style }
enum Style { case short, bob, long }

let wide = 1600, high = 900, fps = 10
let cast = ["You", "Orla", "Dana", "Meera"]
let looks = [
    "You": Look(accent: 0x4F74A8, wall: 0x3C4A5E, skin: 0xC68E68, shirt: 0x24324A, hair: 0x231C1A, style: .short),
    "Orla": Look(accent: 0xBF6F50, wall: 0x6B5248, skin: 0xF0C6A8, shirt: 0x2F5D50, hair: 0xA8522D, style: .long),
    "Dana": Look(accent: 0x2F8F86, wall: 0x46605F, skin: 0xE3B08C, shirt: 0xD9A441, hair: 0x3A2A20, style: .bob),
    "Meera": Look(accent: 0x80619F, wall: 0, skin: 0, shirt: 0, hair: nil, style: .bob),
]
/// The timeline, the sound, where to write, and any seconds to draw as pictures.
let paths = Array(CommandLine.arguments.dropFirst())
guard paths.count >= 3 else { fatalError("usage: video TIMELINE AUDIO VIDEO") }
let timeline = try JSONDecoder().decode(Timeline.self, from: Data(contentsOf: URL(fileURLWithPath: paths[0])))
let frames = timeline.duration * fps / 1_000

/// How loud each side is in each frame, 0 to 1, so mouths and bars move with the real sound.
let loudness: [[Double]] = try {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: paths[1])), count = AVAudioFrameCount(file.length)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count)!
    try file.read(into: buffer)
    let step = Int(file.processingFormat.sampleRate) / fps
    return (0..<2).map { channel in
        (0..<frames).map { frame in
            let from = min(frame * step, Int(count)), to = min(from + step, Int(count))
            var power: Float = 0
            for i in from..<to { power += buffer.floatChannelData![channel][i] * buffer.floatChannelData![channel][i] }
            return min(1, Double((power / Float(step)).squareRoot()) / 0.16)
        }
    }
}()

/// How strongly `who` is shown as speaking at `ms`: rises and falls quickly at the edges of their lines.
func speaking(_ who: String, _ ms: Int) -> Double {
    timeline.lines.filter { $0.who == who && ms >= $0.start - 100 && ms <= $0.end + 300 }
        .map { min(1, Double(ms - $0.start + 100) / 200, Double($0.end + 300 - ms) / 200) }.max() ?? 0
}

// MARK: People

func ellipse(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: x - w / 2, y: y - h / 2, width: w, height: h)) }

func fill(_ path: NSBezierPath, _ color: NSColor) { color.setFill(); path.fill() }

func mix(_ a: Int, _ b: Int, _ amount: Double) -> NSColor { hex(a).blended(withFraction: amount, of: hex(b))! }

/// A person at their desk, in a tile of 640 by 360 points. `voice` opens the mouth.
func person(_ look: Look, _ seed: Double, _ seconds: Double, _ voice: Double) {
    NSGradient(starting: mix(look.wall, 0xFFFFFF, 0.10), ending: mix(look.wall, 0x000000, 0.25))!.draw(in: NSRect(x: 0, y: 0, width: 640, height: 360), angle: 60)
    let glow = mix(look.wall, 0xFFFFFF, 0.18), dim = mix(look.wall, 0x000000, 0.22)
    switch look.style {  // something on the wall behind them
    case .short:
        box(60, 96, 150, 8, 2, dim)
        for (i, h) in [52.0, 44, 58, 48, 38].enumerated() { box(70 + Double(i) * 18, 96 - h, 14, h, 2, i % 2 == 0 ? glow : dim) }
        circle(188, 82, 14, glow)
    case .long:
        box(454, 40, 124, 150, 6, glow)
        box(462, 48, 50, 134, 2, mix(look.wall, 0xFFE9C9, 0.45))
        box(520, 48, 50, 134, 2, mix(look.wall, 0xFFE9C9, 0.45))
    case .bob:
        box(66, 52, 112, 82, 4, glow)
        box(74, 60, 96, 66, 2, mix(look.wall, 0xFFFFFF, 0.32))
        fill(ellipse(560, 250, 44, 120), dim)
        fill(ellipse(530, 270, 36, 96), dim)
        fill(ellipse(590, 272, 36, 92), dim)
    }

    let sway = sin(seconds * 0.55 + seed) * 4, nod = sin(seconds * 0.9 + seed * 2) * 1.5 - voice * 3
    let x = 320 + sway, y = 158 + nod, hair = hex(look.hair ?? 0), skin = hex(look.skin), shade = mix(look.skin, 0x5A2E1C, 0.22)
    if look.style == .long {
        let back = NSBezierPath(roundedRect: NSRect(x: x - 78, y: y - 88, width: 156, height: 226), xRadius: 74, yRadius: 74)
        fill(back, mix(look.hair!, 0x000000, 0.18))
    }
    if look.style == .bob { fill(NSBezierPath(roundedRect: NSRect(x: x - 77, y: y - 88, width: 154, height: 164), xRadius: 66, yRadius: 66), mix(look.hair!, 0x000000, 0.18)) }

    let body = NSBezierPath()
    let sx = 320 + sway * 0.4
    body.move(to: NSPoint(x: sx - 168, y: 372))
    body.curve(to: NSPoint(x: sx - 44, y: 246), controlPoint1: NSPoint(x: sx - 164, y: 282), controlPoint2: NSPoint(x: sx - 118, y: 262))
    body.line(to: NSPoint(x: sx + 44, y: 246))
    body.curve(to: NSPoint(x: sx + 168, y: 372), controlPoint1: NSPoint(x: sx + 118, y: 262), controlPoint2: NSPoint(x: sx + 164, y: 282))
    fill(body, hex(look.shirt))
    fill(ellipse(sx, 248, 92, 44), mix(look.shirt, 0x000000, 0.25))
    fill(ellipse(sx, 243, 78, 42), shade)
    box(x - 28, y + 40, 56, 60, 20, shade)

    fill(ellipse(x - 62, y + 8, 22, 34), shade)
    fill(ellipse(x + 62, y + 8, 22, 34), shade)
    fill(NSBezierPath(roundedRect: NSRect(x: x - 61, y: y - 76, width: 122, height: 152), xRadius: 59, yRadius: 66), skin)

    // The hair in front of the face
    let cap = NSBezierPath()
    switch look.style {
    case .short:
        cap.move(to: NSPoint(x: x - 66, y: y - 14))
        cap.curve(to: NSPoint(x: x + 2, y: y - 98), controlPoint1: NSPoint(x: x - 74, y: y - 72), controlPoint2: NSPoint(x: x - 44, y: y - 98))
        cap.curve(to: NSPoint(x: x + 66, y: y - 14), controlPoint1: NSPoint(x: x + 50, y: y - 98), controlPoint2: NSPoint(x: x + 76, y: y - 66))
        cap.curve(to: NSPoint(x: x + 34, y: y - 50), controlPoint1: NSPoint(x: x + 58, y: y - 26), controlPoint2: NSPoint(x: x + 52, y: y - 44))
        cap.curve(to: NSPoint(x: x - 66, y: y - 14), controlPoint1: NSPoint(x: x - 10, y: y - 42), controlPoint2: NSPoint(x: x - 54, y: y - 56))
    case .long, .bob:
        let part = look.style == .long ? -18.0 : 20.0
        cap.move(to: NSPoint(x: x - 72, y: y + 26))
        cap.curve(to: NSPoint(x: x, y: y - 96), controlPoint1: NSPoint(x: x - 84, y: y - 58), controlPoint2: NSPoint(x: x - 48, y: y - 96))
        cap.curve(to: NSPoint(x: x + 72, y: y + 26), controlPoint1: NSPoint(x: x + 48, y: y - 96), controlPoint2: NSPoint(x: x + 84, y: y - 58))
        cap.curve(to: NSPoint(x: x + part, y: y - 66), controlPoint1: NSPoint(x: x + 60, y: y - 26), controlPoint2: NSPoint(x: x + part + 30, y: y - 46))
        cap.curve(to: NSPoint(x: x - 72, y: y + 26), controlPoint1: NSPoint(x: x + part - 30, y: y - 46), controlPoint2: NSPoint(x: x - 60, y: y - 26))
    }
    fill(cap, hair)

    let blink = (seconds + seed * 1.7).truncatingRemainder(dividingBy: 4.3) < 0.15
    for side in [-1.0, 1] {
        fill(ellipse(x + side * 25, y + 4, 9, blink ? 2 : 11), hex(0x2B2322))
        let brow = NSBezierPath()
        brow.move(to: NSPoint(x: x + side * 16, y: y - 14 - voice * 2))
        brow.curve(to: NSPoint(x: x + side * 36, y: y - 13 - voice * 2), controlPoint1: NSPoint(x: x + side * 22, y: y - 19 - voice * 2), controlPoint2: NSPoint(x: x + side * 30, y: y - 19 - voice * 2))
        brow.lineWidth = 3.5
        brow.lineCapStyle = .round
        mix(look.hair!, look.skin, 0.25).setStroke()
        brow.stroke()
        if look.style == .bob {  // glasses
            let lens = NSBezierPath(roundedRect: NSRect(x: x + side * 25 - 18, y: y - 9, width: 36, height: 28), xRadius: 11, yRadius: 11)
            lens.lineWidth = 3
            hex(0x2B2F36).setStroke()
            lens.stroke()
        }
    }
    if look.style == .bob { box(x - 7, y + 2, 14, 3, 1, hex(0x2B2F36)) }
    let nose = NSBezierPath()
    nose.move(to: NSPoint(x: x - 5, y: y + 25))
    nose.curve(to: NSPoint(x: x + 6, y: y + 24), controlPoint1: NSPoint(x: x - 2, y: y + 29), controlPoint2: NSPoint(x: x + 4, y: y + 29))
    nose.lineWidth = 3
    nose.lineCapStyle = .round
    shade.setStroke()
    nose.stroke()
    if voice > 0.12 {
        fill(ellipse(x, y + 46, 26 - voice * 4, 5 + voice * 15), hex(0x7A3030))
    } else {
        let smile = NSBezierPath()
        smile.move(to: NSPoint(x: x - 14, y: y + 43))
        smile.curve(to: NSPoint(x: x + 14, y: y + 43), controlPoint1: NSPoint(x: x - 7, y: y + 51), controlPoint2: NSPoint(x: x + 7, y: y + 51))
        smile.lineWidth = 3.5
        smile.lineCapStyle = .round
        hex(0x8C4238).setStroke()
        smile.stroke()
    }
}

/// One person's tile, drawn at `x`, `y` and `w` wide, with their name and, while they speak, a ring and moving bars.
func tile(_ who: String, _ x: Double, _ y: Double, _ w: Double, _ frame: Int, small: Bool) {
    let look = looks[who]!, h = w * 9 / 16, active = speaking(who, frame * 1_000 / fps)
    let voice = active * loudness[who == "You" ? 0 : 1][frame], radius = small ? 10.0 : 16.0
    if active > 0 { box(x - 4, y - 4, w + 8, h + 8, radius + 4, hex(0x5BD49A, active)) }
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius).addClip()
    if look.hair == nil {
        box(x, y, w, h, 0, hex(0x262B36))
        let r = h * 0.24
        circle(x + w / 2, y + h / 2, r, hex(look.accent))
        let letters = timeline.people[who]!.split(separator: " ").map { String($0.prefix(1)) }.joined()
        text(letters, x + w / 2, y + h / 2 - r * 0.48, r * 0.8, .semibold, hex(0xFFFFFF), .center)
    } else {
        let move = NSAffineTransform()
        move.translateX(by: x, yBy: y)
        move.scale(by: w / 640)
        move.concat()
        person(look, Double(cast.firstIndex(of: who)!) * 2.1, Double(frame) / Double(fps), voice)
    }
    NSGraphicsContext.restoreGraphicsState()

    let size = small ? 12.0 : 17.0, pad = small ? 8.0 : 14.0, name = small ? who : timeline.people[who]!
    let bars = active > 0 ? size * 1.5 : 0, tall = size * 1.8
    box(x + pad, y + h - tall - pad, width(name, size, .medium) + size * 1.3 + bars, tall, tall / 2, hex(0x0E1116, 0.72))
    for i in 0..<(active > 0 ? 3 : 0) {
        let level = max(0.25, min(1, voice * [0.7, 1.15, 0.85][i])) * size * 0.95
        box(x + pad + size * (0.65 + Double(i) * 0.36), y + h - pad - tall / 2 - level / 2, size * 0.2, level, 2, hex(0x5BD49A))
    }
    text(name, x + pad + size * 0.65 + bars, y + h - tall - pad + (tall - size * 1.2) / 2, size, .medium, hex(0xF4F6F9))
}

// MARK: One frame

/// Where the pointer is `t` seconds into a shared picture that stays up for `length`.
func pointerPlace(_ picture: String, _ t: Double, _ length: Double) -> NSPoint? {
    guard let stops = pointer[picture]?.map({ (at: $0.at < 0 ? length + $0.at : $0.at, x: $0.x, y: $0.y) }) else { return nil }
    let i = stops.lastIndex { $0.at <= t } ?? 0
    guard i > 0 else { return NSPoint(x: stops[0].x, y: stops[0].y) }
    let part = min(1, (t - stops[i].at) / 0.8), ease = part * part * (3 - 2 * part), a = stops[i - 1], b = stops[i]
    return NSPoint(x: a.x + (b.x - a.x) * ease, y: a.y + (b.y - a.y) * ease)
}

func arrow(at p: NSPoint) {
    let path = NSBezierPath()
    path.move(to: p)
    for (dx, dy) in [(0.0, 22.0), (5.2, 17.4), (9.0, 26.0), (13.0, 24.2), (9.3, 15.8), (16.2, 15.4)] { path.line(to: NSPoint(x: p.x + dx, y: p.y + dy)) }
    path.close()
    path.lineWidth = 2.5
    path.lineJoinStyle = .round
    hex(0xFFFFFF).setStroke()
    path.stroke()
    fill(path, hex(0x111318))
}

func draw(frame: Int) {
    let ms = frame * 1_000 / fps, second = ms / 1_000
    box(0, 0, 1600, 900, 0, hex(0x14171D))
    text("Dunnamarsh and Crateling rollout", 24, 17, 17, .semibold, hex(0xE9ECF1))
    text("\(second / 60):\(second % 60 < 10 ? "0" : "")\(second % 60)", 1576, 17, 17, .medium, hex(0x9AA3B2), .right, mono: true)
    box(0, 55, 1600, 1, 0, hex(0x242933))

    let now = timeline.shared.lastIndex { $0.at <= ms }
    guard let now, !timeline.shared[now].picture.isEmpty else {
        for (i, who) in cast.enumerated() { tile(who, 108 + Double(i % 2) * 700, 76 + Double(i / 2) * 402, 684, frame, small: false) }
        return
    }
    let shared = timeline.shared[now], t = Double(ms - shared.at) / 1_000
    let until = now + 1 < timeline.shared.count ? timeline.shared[now + 1].at : timeline.duration
    let whose = shared.by == "You" ? "You are sharing your screen" : "\(shared.by) is sharing their screen"
    circle(33, 94, 5, hex(looks[shared.by]!.accent))
    text(whose, 48, 84, 15, .medium, hex(0xB8C0CD))
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: NSRect(x: 24, y: 122, width: 1280, height: 720), xRadius: 10, yRadius: 10).addClip()
    let move = NSAffineTransform()
    move.translateX(by: 24, yBy: 122)
    move.concat()
    drawScreen(shared.picture, t)
    if let place = pointerPlace(shared.picture, t, Double(until - shared.at) / 1_000) { arrow(at: place) }
    NSGraphicsContext.restoreGraphicsState()
    for (i, who) in cast.enumerated() { tile(who, 1324, 122 + Double(i) * 159, 252, frame, small: true) }
}

/// Draws into 32-bit memory with the origin at the top left.
func render(frame: Int, into memory: UnsafeMutableRawPointer?, stride: Int) -> CGContext {
    let context = CGContext(
        data: memory, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    )!
    context.translateBy(x: 0, y: Double(high))
    context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    draw(frame: frame)
    return context
}

// MARK: Save

if paths.count > 3 {
    for second in paths.dropFirst(3) {
        let image = render(frame: min(frames - 1, Int(Double(second)! * Double(fps))), into: nil, stride: 0).makeImage()!
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(paths[2])/\(second).png"))
    }
    exit(0)
}

let target = URL(fileURLWithPath: paths[2])
try? FileManager.default.removeItem(at: target)
let writer = try AVAssetWriter(outputURL: target, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: wide, AVVideoHeightKey: high,
    AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ],
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 450_000, AVVideoMaxKeyFrameIntervalDurationKey: 4, AVVideoExpectedSourceFrameRateKey: fps],
])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: wide, kCVPixelBufferHeightKey as String: high,
])
writer.add(input)
guard writer.startWriting() else { throw writer.error! }
writer.startSession(atSourceTime: .zero)
for frame in 0..<frames {
    try autoreleasepool {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        _ = render(frame: frame, into: CVPixelBufferGetBaseAddress(buffer!), stride: CVPixelBufferGetBytesPerRow(buffer!))
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        guard adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(frame), timescale: Int32(fps))) else { throw writer.error! }
    }
}
input.markAsFinished()
writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: Int32(fps)))
let finished = DispatchSemaphore(value: 0)
writer.finishWriting { finished.signal() }
finished.wait()
guard writer.status == .completed else { throw writer.error! }
print("\(frames) frames, \(Double(frames) / Double(fps)) s")
