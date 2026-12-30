import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Cuerpo del ícono según la grilla de macOS: 824 pt centrado, radio ~185.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

// Sombra suave bajo el cuerpo.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.30).cgColor)
NSColor.black.setFill(); path.fill()
ctx.restoreGState()

// Degradado índigo a violeta.
ctx.saveGState()
path.addClip()
NSGradient(colors: [NSColor(srgbRed: 0.42, green: 0.36, blue: 1.00, alpha: 1),
                    NSColor(srgbRed: 0.20, green: 0.16, blue: 0.62, alpha: 1)])!
    .draw(in: body, angle: -90)
// Brillo superior sutil.
NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
    .draw(in: NSRect(x: 100, y: 512, width: 824, height: 412), angle: -90)
ctx.restoreGState()

// Llave en blanco, inclinada.
let config = NSImage.SymbolConfiguration(pointSize: 430, weight: .semibold)
    .applying(.init(paletteColors: [.white]))
let key = NSImage(systemSymbolName: "key.fill", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
ctx.saveGState()
ctx.translateBy(x: 512, y: 512)
ctx.rotate(by: -.pi / 4)
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.28).cgColor)
key.draw(in: NSRect(x: -key.size.width / 2, y: -key.size.height / 2, width: key.size.width, height: key.size.height))
ctx.restoreGState()

img.unlockFocus()

let out = CommandLine.arguments[1]
let rep = NSBitmapImageRep(cgImage: img.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
