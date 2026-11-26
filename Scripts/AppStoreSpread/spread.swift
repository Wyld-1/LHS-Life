// Renders the App Store screenshot spreads: for each device, three panels
// drawn as one wide canvas, so the background runs on from one shot to the
// next when they sit side by side in the store.
//
//   swift Scripts/AppStoreSpread/spread.swift "<repo root>"
//
// Inputs: the raw shots in App Store Content/2.0 Screenshots/<device> and
// the bezels in App Store Content/Bezels. Output goes to
// App Store Content/2.0 Screenshots/<device> Spread, one folder per size
// App Store Connect takes, plus a side-by-side preview (not for upload).
//
// Environment, for trying things without editing this file:
//   SPREAD_DEVICE="iPad"         render one device ("iPhone", "iPad", "iPhone Duo")
//   SPREAD_BAND="r,g,b,a"        the band's color, Display P3
//   SPREAD_OUT="/some/folder"    where the "<device> Spread" folders go

import AppKit
import SwiftUI

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let env = ProcessInfo.processInfo.environment
func load(_ path: String) -> NSImage {
    guard let image = NSImage(contentsOf: root.appending(path: path)) else { fatalError("missing \(path)") }
    return image
}

extension Color {
    /// LSSlash: the app's gold, always under black text.
    static let lsSlash = Color(.sRGB, red: 0xF5 / 255.0, green: 0xB8 / 255.0, blue: 0)
    /// The app icon's fill (App Icons/LHS Life Icon.icon), in Display P3.
    /// Vivid royal, deeper and purer than the app's UI blue.
    static let iconBlue = Color(.displayP3, red: 0.047, green: 0.086, blue: 0.682)
    /// Its automatic gradient's lighter top, and a deeper floor.
    static let iconBlueTop = Color(.displayP3, red: 0.16, green: 0.22, blue: 0.86)
    static let iconBlueDeep = Color(.displayP3, red: 0.03, green: 0.055, blue: 0.50)
    /// The band, chosen Nov 25 2026 over a navy one
    /// (SPREAD_BAND="0.02,0.035,0.35,0.68"): blue and gold, the school's
    /// colors, and it holds up at search-result size.
    static let bandGold = Color(.displayP3, red: 0.96, green: 0.72, blue: 0).opacity(0.9)
}

/// The app's LSSlant: a parallelogram leaning right, about 15°.
struct Slant: Shape {
    var lean: CGFloat = 0.27
    func path(in rect: CGRect) -> Path {
        let dx = rect.height * lean
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + dx, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - dx, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Bezel

/// The screen opening of a frame image: which pixels are inside, and their
/// bounds from the top left. Floods out from the middle through the clear
/// pixels, so odd shapes (the Duo's corners, a camera cutout) need no
/// numbers anywhere.
func traceScreen(_ cg: CGImage, _ name: String) -> (inside: [Bool], bounds: CGRect) {
    let w = cg.width, h = cg.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    px.withUnsafeMutableBytes { buf in
        let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    // Mostly clear counts, so the frame's soft inner edge is inside the
    // screen and gets covered by the frame drawn on top.
    func clear(_ i: Int) -> Bool { px[i * 4 + 3] < 200 }

    var inside = [Bool](repeating: false, count: w * h)
    let start = (h / 2) * w + w / 2
    precondition(clear(start), "\(name): the middle isn't screen")
    var stack = [start]
    inside[start] = true
    var minX = w, minY = h, maxX = 0, maxY = 0
    while let i = stack.popLast() {
        let x = i % w, y = i / w
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
        where nx >= 0 && ny >= 0 && nx < w && ny < h {
            let n = ny * w + nx
            if !inside[n] && clear(n) { inside[n] = true; stack.append(n) }
        }
    }
    return (inside, CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
}

/// Repeats the frame's middle column (or row) until the opening has
/// `aspect`, keeping the corners' shape. The iPad frames are the 11-inch
/// model, a little narrower than the 13-inch the shots come from; the two
/// look the same otherwise.
func stretch(_ cg: CGImage, opening: CGRect, to aspect: CGFloat) -> CGImage {
    let w = cg.width, h = cg.height
    let wider = Int((aspect * opening.height - opening.width).rounded())
    let taller = Int((opening.width / aspect - opening.height).rounded())
    guard wider > 0 || taller > 0 else { return cg }
    let nw = w + max(wider, 0), nh = h + max(taller, 0)
    let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cg.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .none
    if wider > 0 {
        let c = w / 2
        ctx.draw(cg.cropping(to: CGRect(x: 0, y: 0, width: c, height: h))!,
                 in: CGRect(x: 0, y: 0, width: c, height: h))
        ctx.draw(cg.cropping(to: CGRect(x: c, y: 0, width: 1, height: h))!,
                 in: CGRect(x: c, y: 0, width: wider, height: h))
        ctx.draw(cg.cropping(to: CGRect(x: c, y: 0, width: w - c, height: h))!,
                 in: CGRect(x: c + wider, y: 0, width: w - c, height: h))
    } else {
        // Image rows run top down; the context's y runs bottom up.
        let c = h / 2
        ctx.draw(cg.cropping(to: CGRect(x: 0, y: 0, width: w, height: c))!,
                 in: CGRect(x: 0, y: nh - c, width: w, height: c))
        ctx.draw(cg.cropping(to: CGRect(x: 0, y: c, width: w, height: 1))!,
                 in: CGRect(x: 0, y: nh - c - taller, width: w, height: taller))
        ctx.draw(cg.cropping(to: CGRect(x: 0, y: c, width: w, height: h - c))!,
                 in: CGRect(x: 0, y: 0, width: w, height: h - c))
    }
    return ctx.makeImage()!
}

/// A device frame with a transparent screen, fitted to a screenshot's shape.
struct Bezel {
    let image: CGImage
    let size: CGSize      // pixels
    let screen: CGRect    // the opening's bounds, pixels, from the top left
    let mask: CGImage     // opaque over the opening

    init(_ name: String, screenAspect: CGFloat) {
        let ns = load("App Store Content/Bezels/\(name).png")
        let original = ns.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let cg = stretch(original, opening: traceScreen(original, name).bounds, to: screenAspect)
        image = cg
        let w = cg.width, h = cg.height
        size = CGSize(width: w, height: h)
        let (inside, bounds) = traceScreen(cg, name)
        screen = bounds

        // One pixel wider all round, under the frame, so no background
        // shows through between the screen and the frame.
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                var on = inside[y * w + x]
                if !on {
                    on = (x > 0 && inside[y * w + x - 1]) || (x < w - 1 && inside[y * w + x + 1])
                        || (y > 0 && inside[(y - 1) * w + x]) || (y < h - 1 && inside[(y + 1) * w + x])
                }
                if on { out.replaceSubrange((y * w + x) * 4 ..< (y * w + x) * 4 + 4, with: [255, 255, 255, 255]) }
            }
        }
        let provider = CGDataProvider(data: Data(out) as CFData)!
        mask = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

struct Device: View {
    let shot: NSImage
    let bezel: Bezel
    let width: CGFloat

    var body: some View {
        let s = width / bezel.size.width
        let height = bezel.size.height * s
        ZStack(alignment: .topLeading) {
            Image(nsImage: shot)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: bezel.screen.width * s, height: bezel.screen.height * s)
                .clipped()
                .offset(x: bezel.screen.minX * s, y: bezel.screen.minY * s)
                .frame(width: width, height: height, alignment: .topLeading)
                .mask {
                    Image(decorative: bezel.mask, scale: 1)
                        .resizable()
                        .frame(width: width, height: height)
                }
            Image(decorative: bezel.image, scale: 1)
                .resizable()
                .frame(width: width, height: height)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .shadow(color: .black.opacity(0.45), radius: width * 0.06, y: width * 0.03)
    }
}

// MARK: - Headline

/// One run of a headline line; `slant` puts it on gold, in black, the way
/// the app marks today and Now.
struct Run { let text: String; var slant = false }

struct Headline: View {
    let lines: [[Run]]
    let size: CGFloat

    var body: some View {
        VStack(spacing: size * 0.155) {
            ForEach(lines.indices, id: \.self) { i in
                HStack(spacing: 0) {
                    ForEach(lines[i].indices, id: \.self) { j in
                        let run = lines[i][j]
                        Text(run.text)
                            .font(.system(size: size, weight: .bold, design: .rounded))
                            .foregroundStyle(run.slant ? Color.black : Color.white)
                            .padding(.horizontal, run.slant ? size * 0.32 : 0)
                            .padding(.vertical, run.slant ? size * 0.02 : 0)
                            .background {
                                if run.slant { Slant().fill(Color.lsSlash) }
                            }
                    }
                }
            }
        }
        .fixedSize()
    }
}

/// The old screenshots' words, which Lion liked.
let headlines: [[[Run]]] = [
    [[Run(text: "Hey La Salle,")],
     [Run(text: "one app", slant: true), Run(text: " for it all")]],
    [[Run(text: "Bells, lunch, grades,")],
     [Run(text: "assignments "), Run(text: "& more", slant: true)]],
    [[Run(text: "Never miss")],
     [Run(text: "a bell", slant: true)]],
]
let shotNames = ["1 Calendar", "2 Schoology", "3 Lock Screen"]
let outNames = ["1 One App", "2 Everything", "3 Never Miss a Bell"]

// MARK: - Layouts

struct Panel {
    let bezel: String
    let width: CGFloat        // the device's
    let top: CGFloat          // the device's; negative runs off the top
    var headlineTop: CGFloat? // nil uses the set's
}

struct SpreadSpec {
    let name: String          // the folder under 2.0 Screenshots
    let panelSize: CGSize
    let fontSize: CGFloat
    let headlineTop: CGFloat
    let panels: [Panel]
    let exports: [(folder: String, size: CGSize)]
}

// Panel 3 everywhere: the device larger and off the top, text underneath.
// The Live Activity is the point, and the crop hides the simulator's lock
// screen date (it can't be set to a real one).
let specs: [SpreadSpec] = [
    SpreadSpec(
        name: "iPhone", panelSize: CGSize(width: 1320, height: 2868),
        fontSize: 116, headlineTop: 190,
        panels: [Panel(bezel: "iPhone Pro - Portrait", width: 1010, top: 640),
                 Panel(bezel: "iPhone Pro - Portrait", width: 1010, top: 640),
                 Panel(bezel: "iPhone Pro - Portrait", width: 1180, top: -420, headlineTop: 2290)],
        // App Store Connect's iPhone slots each take their own sizes: 6.9"
        // for large, 6.3" for medium (it rejected the 6.9" files there).
        // 1206×2622 is 0.06% off the 6.9" proportions, too little to see.
        exports: [("6.9 in (1320x2868)", CGSize(width: 1320, height: 2868)),
                  ("6.3 in (1206x2622)", CGSize(width: 1206, height: 2622))]),
    SpreadSpec(
        name: "iPad", panelSize: CGSize(width: 2064, height: 2752),
        fontSize: 150, headlineTop: 200,
        panels: [// Runs off the bottom: the calendar's evening is empty.
                 Panel(bezel: "iPad Pro - Portrait", width: 1760, top: 740),
                 Panel(bezel: "iPad Pro - Portrait", width: 1760, top: 740),
                 Panel(bezel: "iPad Pro - Portrait", width: 1800, top: -400, headlineTop: 2230)],
        exports: [("13 in (2064x2752)", CGSize(width: 2064, height: 2752))]),
    SpreadSpec(
        name: "iPhone Duo", panelSize: CGSize(width: 1398, height: 2034),
        fontSize: 108, headlineTop: 120,
        panels: [Panel(bezel: "iPhone Duo Closed - Portrait", width: 1050, top: 500),
                 Panel(bezel: "iPhone Duo Closed - Portrait", width: 1050, top: 500),
                 Panel(bezel: "iPhone Duo Closed - Portrait", width: 1300, top: -380, headlineTop: 1610)],
        // The outer screen's own pixels. Check App Store Connect's Duo tab
        // for the sizes it takes.
        exports: [("Closed (1398x2034)", CGSize(width: 1398, height: 2034))]),
]

let bandFill: Color = {
    if let v = env["SPREAD_BAND"] {
        let c = v.split(separator: ",").compactMap { Double($0) }
        return Color(.displayP3, red: c[0], green: c[1], blue: c[2]).opacity(c[3])
    }
    return Color.bandGold
}()

struct Spread: View {
    let spec: SpreadSpec

    var body: some View {
        let p = spec.panelSize
        let total = CGSize(width: p.width * CGFloat(spec.panels.count), height: p.height)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [.iconBlueTop, .iconBlue, .iconBlueDeep], startPoint: .top, endPoint: .bottom)

            // One long slant behind all three devices, crossing the seams, so
            // the shots read as a set when they sit side by side.
            Slant(lean: 0.27)
                .fill(bandFill)
                .frame(width: total.width - p.width * 0.2, height: p.height * 0.314)
                .offset(x: p.width * 0.1, y: p.height * 0.40)

            ForEach(spec.panels.indices, id: \.self) { i in
                let x = p.width * CGFloat(i)
                let panel = spec.panels[i]
                Headline(lines: headlines[i], size: spec.fontSize)
                    .frame(width: p.width)
                    .offset(x: x, y: panel.headlineTop ?? spec.headlineTop)
                let shot = load("App Store Content/2.0 Screenshots/\(spec.name)/\(shotNames[i]).png")
                Device(shot: shot,
                       bezel: Bezel(panel.bezel, screenAspect: shot.size.width / shot.size.height),
                       width: panel.width)
                    .offset(x: x + (p.width - panel.width) / 2, y: panel.top)
            }
        }
        .frame(width: total.width, height: total.height, alignment: .topLeading)
        .clipped()
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Output

/// App Store Connect rejects screenshots with an alpha channel, even a fully
/// opaque one, so everything is redrawn into a context without one.
func write(_ image: CGImage, to url: URL, size: CGSize? = nil) {
    let w = Int(size?.width ?? CGFloat(image.width))
    let h = Int(size?.height ?? CGFloat(image.height))
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.displayP3)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
}

@MainActor func render(_ spec: SpreadSpec) {
    let renderer = ImageRenderer(content: Spread(spec: spec))
    renderer.scale = 1
    // Wide gamut, so the icon's P3 blue isn't clipped to sRGB.
    renderer.colorMode = .extendedLinear
    guard let cg = renderer.cgImage else { fatalError("render failed: \(spec.name)") }

    let base = env["SPREAD_OUT"].map { URL(fileURLWithPath: $0) }
        ?? root.appending(path: "App Store Content/2.0 Screenshots")
    let outDir = base.appending(path: "\(spec.name) Spread")
    write(cg, to: outDir.appending(path: "Spread preview.png"))
    for i in spec.panels.indices {
        let p = spec.panelSize
        let panel = cg.cropping(to: CGRect(x: p.width * CGFloat(i), y: 0, width: p.width, height: p.height))!
        for (folder, size) in spec.exports {
            write(panel, to: outDir.appending(path: "\(folder)/\(outNames[i]).png"), size: size)
        }
    }
    print("wrote \(outDir.path)")
}

MainActor.assumeIsolated {
    for spec in specs where env["SPREAD_DEVICE"].map({ $0 == spec.name }) ?? true {
        render(spec)
    }
}
