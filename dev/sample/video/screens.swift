// The pictures shared during the sample meeting: an invented warehouse product and three slides about its rollout.
// Each fills 1280 by 720 points. Below them are the few drawing helpers that video.swift uses as well.
import AppKit

private let ink = hex(0x1D2433), soft = hex(0x667085), faint = hex(0x98A2B3), rule = hex(0xE4E7EC), paper = hex(0xFFFFFF), wash = hex(0xF5F6F8)
private let brand = hex(0x2F6F5E), brandWash = hex(0xE6F1EE), amber = hex(0xB25E09), amberWash = hex(0xFFF3E0), red = hex(0xB42318), redWash = hex(0xFDECEA)

/// Draws `picture` as it looks `t` seconds after it went up.
func drawScreen(_ picture: String, _ t: Double) {
    box(0, 0, 1280, 720, 0, wash)
    switch picture {
    case "overview": overview()
    case "offline": offline(connected: nil)
    case "reconnect": offline(connected: t)
    case "duplicates": duplicates(merged: false)
    case "merged": duplicates(merged: true)
    case "access": access()
    case "quote": quote(upFront: false)
    case "discount": quote(upFront: true)
    case "plan": plan()
    case "next": next()
    default: fatalError("No picture called \(picture)")
    }
}

/// Where the presenter's pointer goes: seconds after the picture goes up (or, when negative, before it comes down).
let pointer: [String: [(at: Double, x: Double, y: Double)]] = [
    "overview": [(0, 700, 500), (4, 350, 220), (7.5, 610, 220), (10, 610, 220), (12, 560, 372)],
    "offline": [(0, 560, 372), (3, 420, 470), (9, 420, 330), (13, 900, 420)],
    "reconnect": [(0, 900, 420), (0.3, 524, 602), (4, 524, 602), (6, 960, 300), (10, 960, 520)],
    "duplicates": [(0, 960, 520), (2.5, 400, 330), (7, 900, 330), (-2.2, 900, 330), (-1.4, 1180, 152)],
    "merged": [(0, 1180, 152), (1, 380, 170), (10, 380, 170), (12, 860, 600)],
    "access": [(0, 860, 600), (2, 900, 250), (7, 900, 250), (10, 940, 480)],
]

// MARK: The product

/// The product's window: its sidebar and the page's title.
private func page(_ place: String, _ title: String, _ detail: String) {
    box(0, 0, 212, 720, 0, paper)
    box(211, 0, 1, 720, 0, rule)
    box(24, 26, 28, 28, 7, brand)
    for y in [35.0, 40, 45] { box(31, y - 1, 14, 2, 1, paper) }
    text("Crateling", 62, 29, 18, .bold, ink)
    for (i, name) in ["Overview", "Receiving", "Scanners", "Review", "Settings"].enumerated() {
        let y = 88 + Double(i) * 42, here = name == place
        if here { box(12, y, 188, 34, 8, brandWash) }
        text(name, 28, y + 8, 14, here ? .semibold : .regular, here ? brand : soft)
    }
    text("Dunnamarsh Foods", 28, 672, 12, .medium, ink)
    text("Harbor Road", 28, 688, 12, .regular, faint)
    text(title, 244, 28, 24, .bold, ink)
    text(detail, 244, 60, 14, .regular, soft)
}

private func card(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
    box(x, y, w, h, 12, rule)
    box(x + 1, y + 1, w - 2, h - 2, 11, paper)
}

@discardableResult
private func chip(_ words: String, _ x: Double, _ y: Double, _ color: NSColor, _ fill: NSColor) -> Double {
    let w = width(words, 12, .semibold) + 20
    box(x, y, w, 24, 12, fill)
    text(words, x + 10, y + 4, 12, .semibold, color)
    return w
}

private func button(_ words: String, right: Double, _ y: Double) {
    let w = width(words, 14, .semibold) + 32
    box(right - w, y, w, 36, 8, brand)
    text(words, right - w + 16, y + 9, 14, .semibold, paper)
}

private func overview() {
    page("Overview", "Harbor Road", "Tuesday, December 15")
    for (i, stat) in [("Scanners active", "38", "of 42"), ("Count accuracy", "98.9%", "was 94.6%"), ("Full stock count", "2 h 10 min", "was 6 h")].enumerated() {
        let x = 244 + Double(i) * 340
        card(x, 104, 324, 124)
        text(stat.0, x + 20, 122, 13, .medium, soft)
        text(stat.1, x + 20, 146, 34, .bold, ink)
        text(stat.2, x + 20, 194, 13, .regular, faint)
    }
    box(244, 344 - 96, 1004, 72, 12, amberWash)
    box(264, 272, 24, 24, 12, amber)
    text("!", 276, 275, 15, .bold, paper, .center)
    text("61 scans to review", 304, 264, 15, .semibold, ink)
    text("The same pallet arrived twice. Cold room, Thursday, December 10.", 304, 286, 13, .regular, soft)
    text("Review", 1228, 275, 14, .semibold, amber, .right)

    card(244, 340, 1004, 348)
    text("Count accuracy", 264, 358, 15, .semibold, ink)
    text("Each weekly count since the pilot began", 264, 380, 13, .regular, soft)
    let points = [94.6, 95.3, 96.8, 97.4, 98.2, 98.9], left = 316.0, right = 1200.0, low = 644.0, high = 428.0
    let place = { (i: Int) in NSPoint(x: left + (right - left) * Double(i) / 5, y: low - (points[i] - 94) / 6 * (low - high)) }
    for percent in [94.0, 96, 98, 100] {
        let y = low - (percent - 94) / 6 * (low - high)
        box(left - 8, y, right - left + 24, 1, 0, rule)
        text("\(Int(percent))%", left - 16, y - 8, 12, .regular, faint, .right)
    }
    let line = NSBezierPath()
    line.move(to: place(0))
    for i in 1..<points.count { line.line(to: place(i)) }
    line.lineWidth = 3
    line.lineJoinStyle = .round
    brand.setStroke()
    line.stroke()
    for i in points.indices {
        let p = place(i)
        circle(p.x, p.y, 6, paper)
        circle(p.x, p.y, 4.5, brand)
        text(["Nov 2", "Nov 9", "Nov 16", "Nov 23", "Nov 30", "Dec 7"][i], p.x, low + 12, 12, .regular, faint, .center)
    }
    text("94.6%", place(0).x + 8, place(0).y - 26, 13, .semibold, ink)
    text("98.9%", place(5).x, place(5).y - 28, 13, .semibold, ink, .center)
}

/// The test scanner beside what the server has. `connected` is how long the wireless has been back, if it is.
private func offline(connected: Double?) {
    let back = (connected ?? 0) > 2, sent = Int(min(14, max(0, ((connected ?? 0) - 2) * 9)))
    let finished = sent == 14
    page("Scanners", "Test scanner 07", connected == nil ? "14 pallets scanned, connection lost while sending" : "14 pallets scanned, sending again")

    // The scanner
    box(284, 104, 296, 584, 34, hex(0x2A3140))
    box(298, 140, 268, 500, 10, paper)
    box(404, 118, 56, 6, 3, hex(0x465064))
    box(298, 140, 268, 44, 10, back ? brand : red)
    box(298, 164, 268, 20, 0, back ? brand : red)
    text(back ? "Connected" : "No connection", 432, 153, 15, .semibold, paper, .center)
    text(finished ? "All sent" : back ? "Sending" : "Waiting to send", 432, 216, 15, .medium, soft, .center)
    text(finished ? "14" : back ? "\(sent)" : "14", 432, 240, 76, .bold, ink, .center)
    text(back && !finished ? "of 14 scans" : "scans", 432, 336, 15, .regular, soft, .center)
    box(328, 372, 208, 6, 3, rule)
    if back { box(328, 372, 208 * Double(sent) / 14, 6, 3, brand) }
    for i in 0..<3 {
        let y = 404 + Double(i) * 44
        box(318, y, 228, 36, 8, wash)
        text("Pallet T-\(1014 - i)", 330, y + 9, 13, .medium, ink)
        text(finished ? "Sent" : "Saved", 534, y + 9, 13, .regular, finished ? brand : faint, .right)
    }
    let wireless = connected.map { $0 > 1.2 } ?? false
    text("Wireless", 318, 587, 15, .medium, ink)
    box(498, 583, 48, 28, 14, wireless ? brand : hex(0xCBD2DC))
    circle(wireless ? 532 : 512, 597, 11, paper)

    // The server
    card(620, 104, 628, 584)
    text("Received by Crateling", 644, 124, 16, .semibold, ink)
    text(finished ? "14 pallets" : "8 pallets", 1224, 124, 16, .semibold, finished ? brand : amber, .right)
    text("Pallet", 644, 162, 12, .medium, faint)
    text("Scan number", 800, 162, 12, .medium, faint)
    text("What happened", 984, 162, 12, .medium, faint)
    for i in 0..<14 {
        let y = 184 + Double(i) * 31
        box(644, y, 580, 1, 0, rule)
        let here = i < 8, arrived = i < sent
        let color = here || arrived ? ink : hex(0xC4CAD4)
        text("T-\(1001 + i)", 644, y + 7, 13, .medium, color)
        text("07-\(5521 + i)", 800, y + 7, 13, .regular, color, mono: true)
        if arrived {
            text(here ? "Already here, skipped" : "Added", 984, y + 7, 13, .medium, here ? soft : brand)
        } else {
            text(here ? "Saved before the connection dropped" : "Not received", 984, y + 7, 13, .regular, here ? soft : hex(0xC4CAD4))
        }
    }
    box(644, 624, 580, 48, 10, finished ? brandWash : amberWash)
    text(finished ? "14 sent: 8 skipped, 6 added. Nothing counted twice." : "Waiting for 6 more scans from this scanner.", 664, 639, 14, .semibold, finished ? brand : amber)
}

private func duplicates(merged: Bool) {
    page("Review", merged ? "Nothing to review" : "61 pallets counted twice", "Cold room, Thursday, December 10")
    if !merged { button("Merge all 61", right: 1248, 130) }
    card(244, 104, merged ? 1004 : 840, 88)
    for (i, stat) in [("Yogurt in stock", merged ? "61 pallets" : "122 pallets"), ("On the shelf", "61 pallets"), ("To review", merged ? "0" : "61")].enumerated() {
        let x = 268 + Double(i) * 250
        text(stat.0, x, 120, 13, .medium, soft)
        text(stat.1, x, 142, 24, .bold, i == 0 && !merged ? red : ink)
    }
    if merged {
        chip("Merged just now by Dana Whitlow", 1000, 136, brand, brandWash)
    }
    card(244, 208, 1004, merged ? 324 : 480)
    for (words, x) in [("Pallet", 268.0), ("Shelf", 440), ("First scan", 600), ("Second scan", 760), (merged ? "Result" : "Looks like", 940)] {
        text(words, x, 226, 12, .medium, faint)
    }
    for i in 0..<(merged ? 7 : 11) {
        let y = 250 + Double(i) * 38
        box(268, y, 956, 1, 0, rule)
        text("Yogurt Y-\(3301 + i)", 268, y + 10, 14, .medium, ink)
        text("C-\(4 + i / 4)-\(1 + i % 4)", 440, y + 10, 14, .regular, soft)
        text("9:\(40 + i / 6) pm", 600, y + 10, 14, .regular, soft)
        text("9:\(52 + i / 5) pm", 760, y + 10, 14, .regular, merged ? hex(0xC4CAD4) : soft)
        if merged { chip("One pallet kept", 940, y + 7, brand, brandWash) } else { chip("Same pallet, sent twice", 940, y + 7, amber, amberWash) }
    }
    if merged {
        card(244, 548, 1004, 140)
        text("Tonight's order", 268, 566, 15, .semibold, ink)
        text("Updated because the stock changed", 268, 588, 13, .regular, soft)
        box(268, 618, 956, 48, 10, brandWash)
        text("Yogurt, mixed case", 288, 633, 14, .semibold, ink)
        text("Below the level you set for reordering", 520, 633, 14, .regular, soft)
        text("Back on the order", 1204, 633, 14, .semibold, brand, .right)
    }
}

private func access() {
    page("Settings", "Sign-in and activity", "Who can use Crateling, and what they did")
    card(244, 104, 1004, 232)
    text("How people sign in", 268, 124, 16, .semibold, ink)
    for (i, row) in [("Shared code for each shift", "In use at Harbor Road", true), ("Single sign-on", "Connect your company accounts", false)].enumerated() {
        let y = 160 + Double(i) * 80
        box(268, y, 956, 64, 10, row.2 ? brandWash : wash)
        circle(294, y + 32, 9, row.2 ? brand : hex(0xCBD2DC))
        circle(294, y + 32, row.2 ? 4 : 7.5, paper)
        text(row.0, 318, y + 13, 15, .semibold, ink)
        text(row.1, 318, y + 34, 13, .regular, soft)
    }
    chip("In testing with 2 customers", 440, 249, amber, amberWash)
    text("Connect", 1204, 262, 14, .semibold, brand, .right)
    card(244, 352, 1004, 336)
    text("Activity log", 268, 372, 16, .semibold, ink)
    text("Kept for 90 days", 1224, 373, 14, .medium, soft, .right)
    let log = [
        ("1 min ago", "Dana Whitlow", "Merged 61 pallets counted twice in the cold room"), ("6 min ago", "Dana Whitlow", "Turned on large buttons for 4 scanners"),
        ("7:02 am", "Orla Penhallow", "Approved the weekly stock count"), ("6:41 am", "Early shift", "Moved 12 pallets from dock 3 to aisle 9"),
        ("6:15 am", "Early shift", "Received 38 pallets at dock 3"), ("Yesterday", "Late shift", "Closed the freezer count with no differences"),
    ]
    for (i, row) in log.enumerated() {
        let y = 408 + Double(i) * 44
        box(268, y, 956, 1, 0, rule)
        text(row.0, 268, y + 13, 14, .regular, faint)
        text(row.1, 390, y + 13, 14, .semibold, ink)
        text(row.2, 560, y + 13, 14, .regular, soft)
    }
}

// MARK: The slides

private func slide(_ title: String, _ detail: String) {
    box(0, 0, 1280, 720, 0, paper)
    box(0, 0, 10, 720, 0, brand)
    text(title, 80, 60, 40, .bold, ink)
    text(detail, 80, 114, 20, .regular, soft)
    text("Crateling for Dunnamarsh Foods", 80, 672, 14, .medium, faint)
    text("December 15, 2026", 1200, 672, 14, .regular, faint, .right)
}

private func quote(upFront: Bool) {
    slide("Quote for three warehouses", "Software and scanners, with broken scanners replaced")
    text("Warehouse", 80, 180, 15, .medium, faint)
    text("Devices", 480, 180, 15, .medium, faint, .right)
    text("Per month", 680, 180, 15, .medium, faint, .right)
    for (i, row) in [
        ("Harbor Road", "42", upFront ? "$680.40" : "$756"), ("Mill Lane", "58", upFront ? "$939.60" : "$1,044"),
        ("Canal Street", "40", upFront ? "$648" : "$720"), ("Total", "140", upFront ? "$2,268" : "$2,520"),
    ].enumerated() {
        let y = 210 + Double(i) * 64, bold = i == 3
        box(80, y, 600, bold ? 2 : 1, 0, bold ? ink : rule)
        text(row.0, 80, y + 20, 22, bold ? .bold : .medium, ink)
        text(row.1, 480, y + 20, 22, bold ? .bold : .regular, ink, .right)
        text(row.2, 680, y + 20, 22, bold ? .bold : .regular, ink, .right)
    }
    text("Included: training, two half days at each new building", 80, 500, 17, .regular, soft)
    box(780, 180, 420, 386, 18, brandWash)
    text("Per device, per month", 820, 214, 17, .medium, brand)
    text(upFront ? "$16.20" : "$18", 816, 240, 92, .bold, ink)
    box(820, 372, 340, 1, 0, hex(0xBFD9D1))
    text("For the year", 820, 396, 17, .medium, brand)
    text(upFront ? "$27,216" : "$30,240", 820, 422, 40, .bold, ink)
    text(upFront ? "140 devices, 10% off, paid up front" : "140 devices, billed monthly", 820, 480, 16, .regular, soft)
}

private func plan() {
    slide("Rollout plan", "One building at a time, with the old system off by January 31")
    let left = 260.0, right = 1200.0, day = (right - left) / 49  // December 14 to February 1
    let x = { (d: Double) in left + d * day }
    for (i, week) in ["Dec 14", "Dec 21", "Dec 28", "Jan 4", "Jan 11", "Jan 18", "Jan 25", "Feb 1"].enumerated() {
        box(x(Double(i) * 7), 206, 1, 330, 0, rule)
        text(week, x(Double(i) * 7), 180, 14, .medium, faint, .center)
    }
    box(x(10), 206, x(21) - x(10), 330, 0, hex(0xF2F4F7))
    text("Quiet days", (x(10) + x(21)) / 2, 510, 14, .medium, faint, .center)
    let rows: [(String, Double, Double, String, NSColor)] = [
        ("Harbor Road", 4, 24, "Duplicate fix live, no double counts", brand), ("Single sign-on", 7, 23, "Meera tests", hex(0x3E63A8)),
        ("Mill Lane", 28, 49, "Live January 11", brand), ("Canal Street", 42, 49, "Live January 25", brand),
    ]
    for (i, row) in rows.enumerated() {
        let y = 224 + Double(i) * 72, w = x(row.2) - x(row.1)
        text(row.0, 80, y + 13, 18, .semibold, ink)
        box(x(row.1), y, w, 46, 8, row.4)
        if w > 200 { text(row.3, x(row.1) + 12, y + 14, 14, .semibold, paper) } else { text(row.3, x(row.1) - 10, y + 14, 14, .semibold, row.4, .right) }
    }
    box(x(24) - 1, 206, 3, 330, 1, amber)
    box(x(24) - 70, 546, 140, 58, 10, amberWash)
    text("Go or no-go", x(24), 555, 15, .bold, amber, .center)
    text("January 7", x(24), 577, 14, .medium, amber, .center)
    box(x(48) - 1, 206, 3, 330, 1, red)
    box(x(48) - 134, 546, 154, 58, 10, redWash)
    text("Old contract ends", x(48) - 57, 555, 15, .bold, red, .center)
    text("January 31", x(48) - 57, 577, 14, .medium, red, .center)
}

private func next() {
    slide("Next steps", "Who does what, and by when")
    let rows = [
        ("You", "New quote: 10% off, and the Canal Street promise", "Wed, Dec 16", 0x4F74A8), ("Dana", "Duplicate fix live at Harbor Road", "Fri, Dec 18", 0x2F8F86),
        ("You", "Single sign-on test version to Meera", "Mon, Dec 21", 0x4F74A8), ("Meera", "Yes or no on single sign-on", "Wed, Jan 6", 0x80619F),
        ("Meera", "Test the wireless at Canal Street", "Week of Jan 4", 0x80619F), ("Orla", "Finance agrees to pay for the year up front", "Before the call", 0xBF6F50),
    ]
    for (i, row) in rows.enumerated() {
        let y = 176 + Double(i) * 66
        box(80, y, 1120, 1, 0, rule)
        circle(100, y + 33, 17, hex(row.3))
        text(String(row.0.prefix(1)), 100, y + 23, 16, .bold, paper, .center)
        text(row.0, 132, y + 21, 20, .semibold, ink)
        text(row.1, 260, y + 21, 20, .regular, ink)
        text(row.2, 1200, y + 21, 18, .medium, soft, .right)
    }
    box(80, 588, 1120, 52, 10, brandWash)
    text("Go or no-go call: Thursday, January 7", 104, 603, 18, .semibold, brand)
}

// MARK: Drawing

func hex(_ value: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255, alpha: alpha)
}

func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ radius: Double, _ color: NSColor) {
    guard w > 0, h > 0 else { return }
    color.setFill()
    let r = min(radius, w / 2, h / 2)
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
}

func circle(_ x: Double, _ y: Double, _ radius: Double, _ color: NSColor) { box(x - radius, y - radius, radius * 2, radius * 2, radius, color) }

private func styled(_ words: String, _ size: Double, _ weight: NSFont.Weight, _ color: NSColor, _ mono: Bool) -> NSAttributedString {
    let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    return NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: color])
}

func width(_ words: String, _ size: Double, _ weight: NSFont.Weight) -> Double { styled(words, size, weight, .black, false).size().width }

/// Draws one line of text whose left edge, middle or right edge is at `x`, by `align`.
func text(_ words: String, _ x: Double, _ y: Double, _ size: Double, _ weight: NSFont.Weight, _ color: NSColor, _ align: NSTextAlignment = .left, mono: Bool = false) {
    let line = styled(words, size, weight, color, mono), w = line.size().width
    line.draw(at: NSPoint(x: align == .center ? x - w / 2 : align == .right ? x - w : x, y: y))
}
