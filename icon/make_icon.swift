// Vẽ icon kiểu Liquid Glass từ hình ngôi sao trắng trên nền xanh
// Dùng: swiftc make_icon.swift -o make_icon && ./make_icon source.jpg icon_1024.png
import Cocoa
import CoreImage

let args = CommandLine.arguments
let S: CGFloat = 1024
let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
let full = CGRect(x: 0, y: 0, width: S, height: S)

// MARK: 1. Tách ngôi sao (pixel trắng = kênh đỏ cao, nền xanh có kênh đỏ thấp)
let src = CIImage(contentsOf: URL(fileURLWithPath: args[1]))!
let gray = src.applyingFilter("CIColorMatrix", parameters: [
    "inputRVector": CIVector(x: 3, y: 0, z: 0, w: 0),
    "inputGVector": CIVector(x: 3, y: 0, z: 0, w: 0),
    "inputBVector": CIVector(x: 3, y: 0, z: 0, w: 0),
    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
    "inputBiasVector": CIVector(x: -1, y: -1, z: -1, w: 0)]).applyingFilter("CIColorClamp").cropped(to: src.extent)

// Tìm khung bao ngôi sao
let cg = ci.createCGImage(gray, from: src.extent)!
let w = cg.width, h = cg.height
var px = [UInt8](repeating: 0, count: w * h * 4)
let bctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
bctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
var minX = w, minY = h, maxX = 0, maxY = 0
for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4] > 128 {
    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
// toạ độ bitmap: y=0 ở trên -> đổi sang CI (y=0 ở dưới)
let box = CGRect(x: minX, y: h - 1 - maxY, width: maxX - minX + 1, height: maxY - minY + 1)

// Đặt ngôi sao vào giữa icon, cao ~56% thân icon
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let scale = (824 * 0.56) / max(box.width, box.height)
var t = CGAffineTransform(translationX: -box.midX, y: -box.midY)
t = t.concatenating(CGAffineTransform(scaleX: scale, y: scale))
t = t.concatenating(CGAffineTransform(translationX: S / 2, y: S / 2 - 6))
let starMask = gray.transformed(by: t).applyingFilter("CIMaskToAlpha").applyingFilter("CIColorClamp").cropped(to: full)  // alpha = ngôi sao

// MARK: helpers
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CIImage {
    CIImage(color: CIColor(red: r, green: g, blue: b, alpha: a)).cropped(to: full)
}
func masked(_ img: CIImage, by mask: CIImage) -> CIImage {
    img.applyingFilter("CISourceInCompositing", parameters: ["inputBackgroundImage": mask])
}
func blur(_ img: CIImage, _ r: CGFloat) -> CIImage {
    img.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": r]).cropped(to: full)
}
func shift(_ img: CIImage, _ dx: CGFloat, _ dy: CGFloat) -> CIImage {
    img.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: full)
}
func minus(_ a: CIImage, _ b: CIImage) -> CIImage {   // a trừ b
    a.applyingFilter("CISourceOutCompositing", parameters: ["inputBackgroundImage": b])
}
func over(_ top: CIImage, _ bottom: CIImage) -> CIImage { top.composited(over: bottom) }
func linear(_ c0: CIColor, _ c1: CIColor, from p0: CGPoint, to p1: CGPoint) -> CIImage {
    CIFilter(name: "CILinearGradient", parameters: [
        "inputPoint0": CIVector(cgPoint: p0), "inputPoint1": CIVector(cgPoint: p1),
        "inputColor0": c0, "inputColor1": c1])!.outputImage!.cropped(to: full)
}
func radial(_ c: CGPoint, _ r0: CGFloat, _ r1: CGFloat, _ c0: CIColor, _ c1: CIColor) -> CIImage {
    CIFilter(name: "CIRadialGradient", parameters: [
        "inputCenter": CIVector(cgPoint: c), "inputRadius0": r0, "inputRadius1": r1,
        "inputColor0": c0, "inputColor1": c1])!.outputImage!.cropped(to: full)
}

// Squircle (siêu elip, gần đúng dạng bo góc liên tục của Apple)
func squircleMask(_ r: CGRect) -> CIImage {
    let path = CGMutablePath()
    let n: CGFloat = 5.0, steps = 720
    for i in 0...steps {
        let th = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(th), s = sin(th)
        let x = r.midX + r.width / 2 * copysign(pow(abs(c), 2 / n), c)
        let y = r.midY + r.height / 2 * copysign(pow(abs(s), 2 / n), s)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(full)
    ctx.addPath(path); ctx.setFillColor(gray: 1, alpha: 1); ctx.fillPath()
    return CIImage(cgImage: ctx.makeImage()!).applyingFilter("CIMaskToAlpha")
}
let bodyMask = squircleMask(body)

// MARK: 2. Nền thân icon: xanh sâu, sáng dần lên trên
var bg = linear(CIColor(red: 0.00, green: 0.10, blue: 0.62), CIColor(red: 0.20, green: 0.42, blue: 1.00),
                from: CGPoint(x: 0, y: 100), to: CGPoint(x: 0, y: 924))
bg = over(radial(CGPoint(x: 512, y: 980), 0, 620, CIColor(red: 0.55, green: 0.75, blue: 1, alpha: 0.45),
                 CIColor(red: 0.55, green: 0.75, blue: 1, alpha: 0)), bg)
bg = over(radial(CGPoint(x: 512, y: 60), 0, 520, CIColor(red: 0, green: 0.02, blue: 0.3, alpha: 0.45),
                 CIColor(red: 0, green: 0.02, blue: 0.3, alpha: 0)), bg)

// MARK: 3. Ngôi sao kính
// bóng đổ mềm, màu xanh đậm
let starShadow = shift(blur(masked(color(0, 0.03, 0.25, 0.55), by: starMask), 22), 0, -22)
// thân kính: trắng trong, hơi ngả xanh ở dưới
var glass = linear(CIColor(red: 1, green: 1, blue: 1, alpha: 0.96), CIColor(red: 0.80, green: 0.87, blue: 1, alpha: 0.80),
                   from: CGPoint(x: 0, y: 760), to: CGPoint(x: 0, y: 260))
// khúc xạ ở mép: phần mép trong tối/xanh hơn, như độ dày của kính
let innerEdge = minus(color(0.10, 0.30, 0.95, 0.55), blur(starMask, 14))
glass = over(innerEdge, glass)
// vệt sáng chéo bên trong
let sheen = linear(CIColor(red: 1, green: 1, blue: 1, alpha: 0.0), CIColor(red: 1, green: 1, blue: 1, alpha: 0.55),
                   from: CGPoint(x: 600, y: 420), to: CGPoint(x: 420, y: 640))
glass = over(sheen, glass)
glass = masked(glass, by: starMask)
// viền sáng (specular) mép trên-trái, viền phản quang nhẹ mép dưới-phải
let rimTop = blur(minus(starMask, shift(starMask, 5, -6)), 1.2)
let rimBottom = blur(minus(starMask, shift(starMask, -4, 5)), 1.5)
let rims = over(masked(color(1, 1, 1, 1.0), by: rimTop), masked(color(0.75, 0.88, 1, 0.55), by: rimBottom))
// quầng sáng nhẹ quanh ngôi sao (glow)
let glow = blur(masked(color(0.6, 0.8, 1, 0.35), by: starMask), 30)

var content = bg
content = over(glow, content)
content = over(starShadow, content)
content = over(glass, content)
content = over(rims, content)

// MARK: 4. Viền kính của thân icon
let bodyRimTop = blur(minus(bodyMask, shift(bodyMask, 0, -5)), 1.5)
let bodyRimBottom = blur(minus(bodyMask, shift(bodyMask, 0, 4)), 1.5)
let rimFade = linear(CIColor(red: 1, green: 1, blue: 1, alpha: 0.9), CIColor(red: 1, green: 1, blue: 1, alpha: 0.05),
                     from: CGPoint(x: 0, y: 924), to: CGPoint(x: 0, y: 500))
content = over(masked(rimFade, by: bodyRimTop), content)
content = over(masked(color(0.6, 0.75, 1, 0.35), by: bodyRimBottom), content)
// lớp ánh sáng phía trong viền (inner glow)
let innerGlow = minus(color(1, 1, 1, 0.12), blur(bodyMask, 24))
content = over(innerGlow, content)
content = masked(content, by: bodyMask)

// bóng đổ của cả icon
let iconShadow = shift(blur(masked(color(0, 0, 0, 0.35), by: bodyMask), 18), 0, -10)
let final = over(content, iconShadow)

let out = ci.createCGImage(final.applyingFilter("CIColorClamp"), from: full)!
let rep = NSBitmapImageRep(cgImage: out)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("OK", box)
