import AppKit
let size = NSSize(width: 620, height: 440)
let image = NSImage(size: size)
image.lockFocus()
NSColor(calibratedRed: 0.96, green: 0.97, blue: 0.98, alpha: 1).setFill()
NSRect(origin: .zero, size: size).fill()
func label(_ text: String, x: CGFloat, y: CGFloat, font: NSFont, color: NSColor) {
 (text as NSString).draw(at:NSPoint(x:x,y:y),withAttributes:[.font:font,.foregroundColor:color])
}
label("Multica Proxy Helper", x: 132, y: 382, font: .systemFont(ofSize:28, weight:.semibold), color:NSColor(calibratedWhite:0.15,alpha:1))
label("0.1.0 build 6  ·  第二台 Mac 测试版", x: 191, y: 353, font:.systemFont(ofSize:14),color:NSColor(calibratedWhite:0.40,alpha:1))
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x:282,y:264));arrow.line(to:NSPoint(x:338,y:264))
arrow.move(to:NSPoint(x:326,y:276));arrow.line(to:NSPoint(x:338,y:264));arrow.line(to:NSPoint(x:326,y:252))
arrow.lineWidth=3;arrow.lineCapStyle = .round;arrow.lineJoinStyle = .round
NSColor.systemBlue.setStroke();arrow.stroke()
label("拖入 Applications，然后从应用程序中打开",x:142,y:159,font:.systemFont(ofSize:16,weight:.medium),color:NSColor(calibratedWhite:0.15,alpha:1))
label("独立工具 · 保留目标电脑的 Multica 连接 · 无个人配置",x:135,y:133,font:.systemFont(ofSize:12),color:NSColor(calibratedWhite:0.40,alpha:1))
image.unlockFocus()
let bitmap = NSBitmapImageRep(data:image.tiffRepresentation!)!
try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
