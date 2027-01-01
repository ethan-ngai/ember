import AppKit
import SwiftUI

/// Films Ember's real views off screen, with a fake backlight and a throwaway store, so neither the
/// keyboard nor the user's settings change. Usage: Film.app/Contents/MacOS/Film <output folder>
final class StillBacklight: KeyboardBacklight {
    var duty: Int? { 54 }
    let canSetDuty = false
    func setDuty(_ duty: Int) {}
    /// Unknown, or the panel would adopt it whenever it appears.
    var brightness: Double? { nil }
    func fade(to brightness: Double, milliseconds: Int, commit: Bool) {}
    func setIdleDimmingSuspended(_ suspended: Bool) {}
    func observeBrightness(_ handler: (@Sendable (Double) -> Void)?) {}
}

/// Always drawn as if it were in front.
final class FilmWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
    override var backingScaleFactor: CGFloat { 4 }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    @objc(hasKeyAppearance) var filmKey: Bool { true }
    @objc(_hasActiveAppearance) var filmActive: Bool { true }
    @objc(_hasActiveAppearanceIgnoringKeyFocus) var filmActive2: Bool { true }
    @objc(_hasMainAppearance) var filmMain: Bool { true }
    @objc(_hasKeyAppearance) var filmKey2: Bool { true }
    @objc(_hasActiveControls) var filmControls: Bool { true }
}

let SCALE = 4.0
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let suite = "ember-film"
let defaults = UserDefaults(suiteName: suite)!
defaults.removePersistentDomain(forName: suite)
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.appearance = NSAppearance(named: .darkAqua)
/// How much light the room has, 0...1.
var light = 0.5
let model = AppModel(backlight: .success(StillBacklight()), store: SettingsStore(defaults: defaults), readConditions: { [] }, readLight: { $0 == .room ? light : 0.6 })
let updater = Updater()

func settle(_ seconds: Double = 0.05) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

func save(_ image: CGImage, _ name: String) {
    let url = output.appendingPathComponent(name + ".png")
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
}

func draw(_ view: some View, _ name: String, scale: Double) {
    let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
    renderer.scale = scale
    save(renderer.cgImage!, name)
}

// MARK: Menu bar panel: one still for each place of the slider, in 400ths.

for step in stride(from: 20, through: 240, by: 1) {
    let position = Double(step) / 400
    model.setLevel(KeyboardLevel(sliderPosition: position))
    draw(MenuPanel(model: model, updater: updater), "panel-\(step)", scale: 6)
    // The ticks under the pointer rise.
    filmPointer = position
    draw(MenuPanel(model: model, updater: updater), "drag-\(step)", scale: 6)
    filmPointer = nil
}
let pad = 60.0
func plate(_ size: CGSize, radius: Double, fill: Color) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return shape.fill(fill)
        .overlay { shape.strokeBorder(.white.opacity(0.13), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.65), radius: 22, y: 12)
        .frame(width: size.width, height: size.height)
        .padding(pad)
}
let panelSize = NSHostingView(rootView: MenuPanel(model: model, updater: updater)).fittingSize
print("panel", panelSize)
draw(plate(panelSize, radius: 14, fill: Color(red: 0.125, green: 0.128, blue: 0.136).opacity(0.93)), "panel-plate", scale: 4)
draw(plate(CGSize(width: 700, height: 532), radius: 11, fill: .black), "window-plate", scale: 2)

// MARK: Menu bar, with the app's icon as `MenuBarLabel` draws it.

for isDimming in [false, true] {
    draw(HStack(spacing: 15) {
        Image("MenuBarIcon").renderingMode(.template).opacity(isDimming ? 1 : 0.45)
        Image(systemName: "battery.75percent").font(.system(size: 16))
        Image(systemName: "wifi").font(.system(size: 13, weight: .medium))
        Image(systemName: "switch.2").font(.system(size: 13, weight: .medium))
        Text("Mon Dec 28  1:42 AM").font(.system(size: 13, weight: .medium)).monospacedDigit()
    }
    .foregroundStyle(.white.opacity(0.92))
    .padding(.horizontal, 12).frame(width: 330, height: 30, alignment: .trailing), isDimming ? "bar-on" : "bar-off", scale: 6)
}

// MARK: Pointer, shortcut and titles.

let arrow = NSCursor.arrow
print("arrow", arrow.image.size, arrow.hotSpot)
draw(Image(nsImage: arrow.image).resizable().frame(width: arrow.image.size.width, height: arrow.image.size.height), "arrow", scale: 12)
draw(HStack(spacing: 5) {
    ModifierTiles(modifiers: [.command])
    Image(systemName: "plus").font(.caption).foregroundStyle(.secondary)
    KeyTile(systemImage: "sun.min")
}.padding(4), "tiles", scale: 16)

CTFontManagerRegisterFontsForURL(output.deletingLastPathComponent().appendingPathComponent("fonts/figtree-560.ttf") as CFURL, .process, nil)
func title(_ text: String, _ size: Double, _ name: String, color: Color = Color(red: 0.953, green: 0.949, blue: 0.941), tracking: Double = -0.035) {
    draw(Text(text).font(.custom("FilmFigtree", fixedSize: size)).tracking(size * tracking).foregroundStyle(color).fixedSize().padding(size * 0.3), "t-" + name, scale: 2)
}
let quiet = Color(red: 0.66, green: 0.66, blue: 0.67)
title("This is as dim as macOS goes.", 76, "macos")
title("Ember goes lower.", 92, "ember")
// By how much the LEDs are on for a shorter time than at the macOS minimum, where it is 54 ticks.
for duty in 1...54 { title((54 / Double(duty)).formatted(.number.precision(.fractionLength(duty > 5 && duty < 54 ? 1 : 0))) + "×", 150, "times-\(duty)", tracking: -0.045) }
title("dimmer than the macOS minimum", 46, "times", color: quiet, tracking: -0.02)
title("macOS minimum", 26, "mark", color: Color(red: 0.86, green: 0.86, blue: 0.87), tracking: -0.01)
title("Only with Ember", 26, "only", color: Color(red: 1, green: 0.55, blue: 0.3), tracking: -0.01)
title("macOS minimum", 62, "left")
title("Ember", 62, "right", color: Color(red: 1, green: 0.55, blue: 0.3))
title("Hold Command and", 78, "keys1")
title("press a brightness key.", 78, "keys2")
title("Follow the light in the room.", 72, "follow")
title("Dim automatically.", 72, "schedule")
title("Make exceptions.", 72, "exceptions")
title("Go dark when you’re idle.", 76, "idle")
title("Ember", 128, "name")
title("Dim your MacBook keyboard below the macOS minimum.", 46, "slogan", color: quiet, tracking: -0.02)
title("Free and open source", 34, "free", color: quiet, tracking: -0.01)
title("ember.ethanngai.com", 34, "url", tracking: -0.01)

// MARK: Settings. The sidebar's glass and its labels do not draw into a bitmap, and the title bar draws a shade that the
// live window does not have: those are drawn here, where they are in the live window.

model.setLevel(KeyboardLevel(sliderPosition: 0.41))
model.setIdleTimeout(10)
let window = FilmWindow(contentRect: NSRect(x: -9000, y: 0, width: 700, height: 500), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
window.appearance = NSAppearance(named: .darkAqua)
window.contentViewController = NSHostingController(rootView: SettingsView(model: model, updater: updater))
window.setFrameOrigin(NSPoint(x: -9000, y: 0))
window.orderBack(nil)
settle(1)
let whole = window.contentView!.superview!
let height = whole.bounds.height
print("window", whole.bounds.size)
func find(_ v: NSView, _ name: String) -> NSView? { String(describing: type(of: v)).hasPrefix(name) ? v : v.subviews.lazy.compactMap { find($0, name) }.first }
let list = find(whole, "SwiftUIOutlineListView") as! NSOutlineView

struct Side: View {
    let selected: Int
    let rows = [("Brightness", "sun.max"), ("Automation", "clock"), ("Shortcuts", "command"), ("General", "gearshape")]
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.ground
            Rectangle().fill(.white.opacity(0.1)).frame(width: 0.5).offset(x: 143.5)
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(red: 224 / 255, green: 130 / 255, blue: 80 / 255))
                .frame(width: 124, height: 32).offset(x: 10, y: 42 + 32 * Double(selected))
            ForEach(Array(rows.enumerated()), id: \.offset) { row, item in
                HStack(spacing: 0) {
                    Image(systemName: item.1).font(.system(size: 15)).foregroundStyle(.white.opacity(0.55)).frame(width: 26).opacity(row == selected ? 0 : 1)
                    Text(item.0).font(.system(size: 13, weight: row == selected ? .semibold : .medium)).foregroundStyle(.white).padding(.leading, 4)
                }.frame(height: 32).offset(x: 16, y: 42 + 32 * Double(row))
            }
            ForEach(Array([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 0.996, green: 0.737, blue: 0.18), Color(white: 0.27)].enumerated()), id: \.offset) { index, color in
                Circle().fill(color).frame(width: 14, height: 14).offset(x: 9 + 23 * Double(index), y: 9)
            }
        }.frame(width: 144, height: 532)
    }
}
for (row, title) in [(0, "Brightness"), (1, "Automation")] {
    draw(Side(selected: row), "side-\(row)", scale: SCALE)
    // Apart from the rest, because it hops.
    draw(Image(systemName: Side(selected: 0).rows[row].1).font(.system(size: 15)).foregroundStyle(.white).frame(width: 26, height: 32), "symbol-\(row)", scale: SCALE)
    draw(Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.85)).frame(width: 556, height: 32, alignment: .leading).offset(x: 15).background(Color.ground), "title-\(row)", scale: SCALE)
}

func picture() -> CGImage {
    let size = whole.bounds.size
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * SCALE), pixelsHigh: Int(size.height * SCALE),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    whole.cacheDisplay(in: whole.bounds, to: rep)
    return rep.cgImage!
}
func pane(_ name: String, wait: Double = 0.06) { settle(wait); save(picture(), "set-" + name) }

/// Films an animation of the app itself, slowed down. The times go into `times.json`.
/// What moves far needs to be slower, or the motion blur shows single pictures.
var times: [String: [Double]] = [:]
func film(_ name: String, seconds: Double, slowness: Double = 80, _ action: () -> Void) {
    filmSlowness = slowness
    settle(0.1)
    let start = Date()
    action()
    var at: [Double] = []
    while Date().timeIntervalSince(start) < seconds * slowness {
        settle(0.03)
        at.append(Date().timeIntervalSince(start) / slowness)
        save(picture(), "set-\(name)-\(at.count - 1)")
    }
    filmSlowness = 0.001
    settle(0.3)
    times[name] = at
    print(name, at.count)
}

pane("manual", wait: 0.5)
film("follow", seconds: 0.45, slowness: 500) { model.setBrightness(.following(.room)) }
pane("curve", wait: 0.4)

// Drags the stop for lamplight.
filmStop = 2
pane("near", wait: 0.3)
filmGrabs = true
for step in 0...50 {
    model.setCurve(KeyboardLevel(sliderPosition: 0.3 + 0.0028 * Double(step)), atStop: 2, for: .room)
    pane("drag-\(step)", wait: 0.35)
}
filmStop = nil; filmGrabs = false
settle(0.6)
// From daylight to the dark; lamplight is in the middle.
for step in 0...250 {
    light = 1 - 0.004 * Double(step)
    model.setBrightness(.fixed(.off)); model.setBrightness(.following(.room))
    pane("light-\(step)", wait: 0.35)
}

film("page", seconds: 0.4) { list.selectRowIndexes([1], byExtendingSelection: false) }
pane("auto", wait: 0.4)
var schedule = model.settings.schedule
film("hours", seconds: 0.4) { schedule.triggers = [.hours]; model.setSchedule(schedule) }
pane("auto-hours", wait: 0.4)
film("night", seconds: 0.4) { schedule.triggers = [.hours, .nightShift]; model.setSchedule(schedule) }
pane("auto-night", wait: 0.4)
let scroll = find(whole, "HostingScrollView") as! NSScrollView
let most = scroll.documentView!.frame.height - scroll.contentView.bounds.height
print("scrolls", most)
for step in 0...60 {
    scroll.contentView.scroll(to: NSPoint(x: 0, y: most * Double(step) / 60)); scroll.reflectScrolledClipView(scroll.contentView)
    pane("scroll-\(step)")
}

// The menu of the first exception: the system's own, with the picker's choices, because the picker cannot be clicked off
// screen. A menu can only be open on the screen, so it shows there for a moment, in a corner. Its glass does not draw into a
// bitmap: `menu-plate` stands in for it.
let menu = NSMenu()
for title in ["No change", "Pause dimming", "Turn keys off"] { menu.addItem(withTitle: title, action: #selector(NSApplication.hide(_:)), keyEquivalent: "") }
menu.items[0].state = .on
menu.autoenablesItems = false
let corner = NSWindow(contentRect: NSRect(x: 40, y: 200, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: false)
corner.backgroundColor = .clear; corner.orderFrontRegardless()
var shown = -1
let steps = Timer(timeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated {
    guard let open = app.windows.first(where: { $0.isVisible && String(describing: type(of: $0)) == "NSPopupMenuWindow" }) else { return }
    if shown < menu.items.count {
        // -1: nothing chosen yet.
        menu.perform(NSSelectorFromString("highlightItem:"), with: shown < 0 ? nil : menu.items[shown])
        let view = open.contentView!.superview ?? open.contentView!, size = view.bounds.size
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 6), pixelsHigh: Int(size.height * 6), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        save(rep.cgImage!, "menu-\(shown + 1)")
        if shown < 0 { print("menu", size); draw(plate(size, radius: 13, fill: Color(red: 0.155, green: 0.158, blue: 0.166)), "menu-plate", scale: 4) }
        shown += 1
    } else { menu.cancelTracking() }
} }
RunLoop.main.add(steps, forMode: .common)
menu.popUp(positioning: nil, at: .zero, in: corner.contentView)
steps.invalidate(); corner.orderOut(nil)
model.setReaction(.turnOff, to: .externalKeyboard)
pane("picked", wait: 0.5)
try! JSONEncoder().encode(times).write(to: output.appendingPathComponent("times.json"))
defaults.removePersistentDomain(forName: suite)
