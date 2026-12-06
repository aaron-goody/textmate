// Generate TextMate’s document icons: a page with a folded corner, the app
// icon’s flower and a label such as RUBY, one «name».icns per entry of a
// .docicons list (see DocumentIcons.docicons).
//
// Usage: generate_document_icons.swift «list.docicons» «AppIcon.icon» «outdir»
//
// The flower is the app icon rendered by Icon Composer’s ictool, so the
// document icons follow it when it changes. bin/rave runs this for ‘files’
// entries ending in .docicons.

import AppKit
import CoreText

let args = CommandLine.arguments
guard args.count == 4 else {
	FileHandle.standardError.write("usage: generate_document_icons «list.docicons» «AppIcon.icon» «outdir»\n".data(using: .utf8)!)
	exit(64)
}
let (listPath, appIconPath, outDir) = (args[1], args[2], args[3])

func run (_ path: String, _ arguments: [String]) {
	let p = Process()
	p.executableURL = URL(fileURLWithPath: path)
	p.arguments = arguments
	p.standardOutput = FileHandle.nullDevice
	try! p.run()
	p.waitUntilExit()
	guard p.terminationStatus == 0 else {
		FileHandle.standardError.write("\(path) failed with status \(p.terminationStatus)\n".data(using: .utf8)!)
		exit(1)
	}
}

func shell (_ command: String) -> String {
	let p = Process(), pipe = Pipe()
	p.executableURL = URL(fileURLWithPath: "/bin/sh")
	p.arguments = [ "-c", command ]
	p.standardOutput = pipe
	try! p.run()
	p.waitUntilExit()
	return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)!.trimmingCharacters(in: .whitespacesAndNewlines)
}

// ============
// = App icon =
// ============

let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("document-icons-\(getpid())")
try? FileManager.default.removeItem(at: work)
try! FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: work) }

let ictool = shell("xcode-select -p") + "/../Applications/Icon Composer.app/Contents/Executables/ictool"
let appIconPNG = work.appendingPathComponent("AppIcon.png").path
run(ictool, [ appIconPath, "--export-image", "--output-file", appIconPNG, "--platform", "macOS", "--rendition", "Default", "--width", "1024", "--height", "1024", "--scale", "1" ])
let appIcon = NSImage(contentsOfFile: appIconPNG)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!

// ========
// = Page =
// ========

// Geometry in a 1024 × 1024 canvas, y down, like macOS 26’s document icons.
let page   = CGRect(x: 196, y: 92, width: 632, height: 840)
let radius: CGFloat = 26
let fold:   CGFloat = 230  // size of the folded corner

func pagePath () -> CGPath {
	let p = CGMutablePath()
	p.move(to: CGPoint(x: page.minX + radius, y: page.minY))
	p.addLine(to: CGPoint(x: page.maxX - fold, y: page.minY))
	p.addLine(to: CGPoint(x: page.maxX, y: page.minY + fold))
	p.addArc(tangent1End: CGPoint(x: page.maxX, y: page.maxY), tangent2End: CGPoint(x: page.minX, y: page.maxY), radius: radius)
	p.addArc(tangent1End: CGPoint(x: page.minX, y: page.maxY), tangent2End: CGPoint(x: page.minX, y: page.minY), radius: radius)
	p.addArc(tangent1End: CGPoint(x: page.minX, y: page.minY), tangent2End: CGPoint(x: page.maxX, y: page.minY), radius: radius)
	p.closeSubpath()
	return p
}

func flapPath () -> CGPath {
	let r: CGFloat = 34
	let p = CGMutablePath()
	p.move(to: CGPoint(x: page.maxX - fold, y: page.minY))
	p.addArc(tangent1End: CGPoint(x: page.maxX - fold, y: page.minY + fold), tangent2End: CGPoint(x: page.maxX, y: page.minY + fold), radius: r)
	p.addLine(to: CGPoint(x: page.maxX, y: page.minY + fold))
	p.closeSubpath()
	return p
}

func drawLabel (_ text: String, in ctx: CGContext) {
	let maxWidth = page.width - 2 * 70
	var size: CGFloat = 112
	var line: CTLine
	repeat {
		let font = NSFont.systemFont(ofSize: size, weight: .heavy)
		let attributes: [NSAttributedString.Key: Any] = [ .font: font, .foregroundColor: NSColor(srgbRed: 0.47, green: 0.47, blue: 0.50, alpha: 1), .kern: size * 0.02 ]
		line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
		size -= 4
	} while CTLineGetTypographicBounds(line, nil, nil, nil) > maxWidth && size > 40
	let width = CTLineGetTypographicBounds(line, nil, nil, nil)
	ctx.saveGState()
	ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
	ctx.textPosition = CGPoint(x: page.midX - width / 2, y: 842)
	CTLineDraw(line, ctx)
	ctx.restoreGState()
}

func render (label: String, pixels: Int) -> CGImage {
	let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
	let scale = CGFloat(pixels) / 1024
	ctx.translateBy(x: 0, y: CGFloat(pixels))
	ctx.scaleBy(x: scale, y: -scale)  // 1024 canvas, y down
	ctx.interpolationQuality = .high

	// Page with a soft shadow and a subtle top-to-bottom shading.
	ctx.saveGState()
	ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.28))
	ctx.addPath(pagePath())
	ctx.setFillColor(CGColor(gray: 1, alpha: 1))
	ctx.fillPath()
	ctx.restoreGState()
	ctx.saveGState()
	ctx.addPath(pagePath())
	ctx.clip()
	let shade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [ CGColor(gray: 1, alpha: 1), CGColor(gray: 0.94, alpha: 1) ] as CFArray, locations: [ 0, 1 ])!
	ctx.drawLinearGradient(shade, start: CGPoint(x: page.minX, y: page.minY), end: CGPoint(x: page.maxX, y: page.maxY), options: [])
	ctx.restoreGState()
	ctx.saveGState()
	ctx.addPath(pagePath())
	ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.10))
	ctx.setLineWidth(2)
	ctx.strokePath()
	ctx.restoreGState()

	// Folded corner.
	ctx.saveGState()
	ctx.setShadow(offset: CGSize(width: -6, height: 8), blur: 16, color: CGColor(gray: 0, alpha: 0.16))
	ctx.addPath(flapPath())
	ctx.setFillColor(CGColor(gray: 0.98, alpha: 1))
	ctx.fillPath()
	ctx.restoreGState()
	ctx.saveGState()
	ctx.addPath(flapPath())
	ctx.clip()
	let flapShade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [ CGColor(gray: 0.90, alpha: 1), CGColor(gray: 1, alpha: 1) ] as CFArray, locations: [ 0, 1 ])!
	ctx.drawLinearGradient(flapShade, start: CGPoint(x: page.maxX - fold, y: page.minY + fold), end: CGPoint(x: page.maxX - fold / 2, y: page.minY + fold / 2), options: [])
	ctx.restoreGState()

	// The app icon: larger on small icons, where there is no label.
	let showLabel = !label.isEmpty && pixels >= 64
	let side: CGFloat = showLabel ? 400 : 470
	let center = CGPoint(x: page.midX, y: showLabel ? 470 : 520)
	let iconRect = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
	ctx.saveGState()
	ctx.translateBy(x: 0, y: iconRect.minY + iconRect.maxY)
	ctx.scaleBy(x: 1, y: -1)
	ctx.draw(appIcon, in: iconRect)
	ctx.restoreGState()

	if showLabel {
		drawLabel(label, in: ctx)
	}
	return ctx.makeImage()!
}

func writePNG (_ image: CGImage, to path: String) {
	let rep = NSBitmapImageRep(cgImage: image)
	try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

// =========
// = Icons =
// =========

let entries = try! String(contentsOfFile: listPath, encoding: .utf8)
	.split(separator: "\n", omittingEmptySubsequences: true)
	.filter { !$0.hasPrefix("#") }
	.map { line -> (String, String) in
		let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
		return (String(fields[0]), fields.count > 1 ? String(fields[1]) : "")
	}

try! FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
// One image per pixel size, up to 512 (like the old icons): an @2x variant of
// the same size would be a duplicate, and 1024 would more than double the size.
let sizes = [ (16, 1), (32, 1), (32, 2), (128, 1), (256, 1), (512, 1) ]
for (name, label) in entries {
	let iconset = work.appendingPathComponent("\(name).iconset").path
	try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
	for (points, scale) in sizes {
		writePNG(render(label: label, pixels: points * scale), to: "\(iconset)/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png")
	}
	run("/usr/bin/iconutil", [ "-c", "icns", "-o", "\(outDir)/\(name).icns", iconset ])
}
