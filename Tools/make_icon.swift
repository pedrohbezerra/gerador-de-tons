import AppKit

let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let bg = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.13, green: 0.14, blue: 0.20, alpha: 1),
                    NSColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1)])!.draw(in: bg, angle: -90)

let wave = NSBezierPath()
let steps = 400
for i in 0...steps {
    let t = Double(i) / Double(steps)
    let x = 190 + t * 644
    let y = 512 + sin(t * 2 * .pi * 2.5) * 170 * sin(t * .pi)
    i == 0 ? wave.move(to: NSPoint(x: x, y: y)) : wave.line(to: NSPoint(x: x, y: y))
}
wave.lineWidth = 46
wave.lineCapStyle = .round
wave.lineJoinStyle = .round
NSColor(red: 0.25, green: 0.52, blue: 1.0, alpha: 1).setStroke()
wave.stroke()
img.unlockFocus()

let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
