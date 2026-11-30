import Accelerate
import CoreGraphics
import Foundation

/// Puts a model's coarse mask onto the photo's own edges. Segment Anything answers at 256 × 256, so on a
/// 2500-pixel photo every mask pixel covers about ten: stretched as it is, a selection's edge runs in steps
/// beside tree tops and ridges, and an adjustment masked by it leaves light blocks of sky around them
/// (seen 2026-11-30, Select Sky on the manual's lake). The guided filter (He, Sun and Tang, 2010), with the
/// photo's colour as its guide, moves the edge to where the photo changes, while keeping the model's decision
/// of what is inside. Colour, not brightness alone: snow and sky are equally bright, blue and white are not.
public enum MaskRefinement {
    /// The photo's three channels (0...255, sRGB) with its longer side at most `maxSide`, made once per photo.
    /// 1024 looked the same as 2048 on the lake (the answer is resampled to the photo afterwards) with a quarter of
    /// the pixels, which matters for Magic Select: every click refines again.
    public struct Guide: Sendable, Equatable {
        public let width: Int, height: Int
        public let red: [Float], green: [Float], blue: [Float]

        public init(width: Int, height: Int, red: [Float], green: [Float], blue: [Float]) {
            precondition(red.count == width * height && green.count == red.count && blue.count == red.count)
            self.width = width; self.height = height
            self.red = red; self.green = green; self.blue = blue
        }

        /// A grey guide (the three channels alike).
        public init(_ gray: GrayImage) {
            self.init(width: gray.width, height: gray.height, red: gray.values, green: gray.values, blue: gray.values)
        }
    }

    public static func guide(_ image: CGImage, maxSide: Int = 1024) -> Guide {
        let k = min(1, Double(maxSide) / Double(max(image.width, image.height)))
        let w = max(1, Int((Double(image.width) * k).rounded())), h = max(1, Int((Double(image.height) * k).rounded()))
        // Drawn straight into an sRGB context at the guide's size: Core Graphics scales and converts at once.
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        func channel(_ c: Int) -> [Float] {
            var out = [Float](repeating: 0, count: w * h)
            bytes.withUnsafeBufferPointer { b in
                vDSP_vfltu8(b.baseAddress! + c, 4, &out, 1, vDSP_Length(w * h))
            }
            return out
        }
        return Guide(width: w, height: h, red: channel(0), green: channel(1), blue: channel(2))
    }

    /// `mask` (0...255, any size) with its edges moved onto `guide`'s, answered at `width` × `height`.
    /// `radius` defaults to four of the mask's pixels as seen at the guide's size: SAM's edge can sit two or three
    /// of its pixels off a tree top, and a smaller window can't reach the sky it left out (2026-11-30, the lake:
    /// 1.5 pixels left a soft pale band, 4 followed the trees). The filter's answer is soft for about a radius on
    /// each side of an edge, which would leave a pale rim; `contrast` steepens it about the middle (2: on a stepped
    /// ridge the rim 4+ pixels out went from 1,645 wrong pixels stretched to under 20, MaskRefinementTests).
    public static func refine(_ mask: GrayImage, guide: Guide, width: Int, height: Int,
                              radius: Int? = nil, eps: Float = 1e-3, contrast: Float = 2) -> GrayImage {
        let w = guide.width, h = guide.height
        let scale = max(Double(w) / Double(mask.width), Double(h) / Double(mask.height))
        let r = radius ?? max(2, Int((scale * 4).rounded()))
        // Accelerate throughout (seventeen box means over the guide's pixels), so it is quick also in a Debug build.
        func mean(_ x: [Float]) -> [Float] { box(x, w, h, r) }
        let p = vDSP.divide(scaled(mask, w, h).values, 255)
        let I = [guide.red, guide.green, guide.blue].map { vDSP.divide($0, 255) }
        let mI = I.map(mean), mP = mean(p)
        // The covariance of each channel with the mask, and the channels' 3 × 3 covariance (+ eps on the diagonal).
        let cov = (0..<3).map { c in vDSP.subtract(mean(vDSP.multiply(I[c], p)), vDSP.multiply(mI[c], mP)) }
        func sigma(_ c: Int, _ d: Int) -> [Float] {
            let s = vDSP.subtract(mean(vDSP.multiply(I[c], I[d])), vDSP.multiply(mI[c], mI[d]))
            return c == d ? vDSP.add(eps, s) : s
        }
        let rr = sigma(0, 0), rg = sigma(0, 1), rb = sigma(0, 2), gg = sigma(1, 1), gb = sigma(1, 2), bb = sigma(2, 2)
        // a = Σ⁻¹ · cov, by the adjugate of the symmetric Σ.
        func m(_ x: [Float], _ y: [Float]) -> [Float] { vDSP.multiply(x, y) }
        func minus(_ x: [Float], _ y: [Float]) -> [Float] { vDSP.subtract(x, y) }
        let c00 = minus(m(gg, bb), m(gb, gb)), c01 = minus(m(gb, rb), m(rg, bb)), c02 = minus(m(rg, gb), m(gg, rb))
        let c11 = minus(m(rr, bb), m(rb, rb)), c12 = minus(m(rb, rg), m(rr, gb)), c22 = minus(m(rr, gg), m(rg, rg))
        let det = vDSP.add(vDSP.add(m(rr, c00), m(rg, c01)), m(rb, c02))
        func row(_ x: [Float], _ y: [Float], _ z: [Float]) -> [Float] {
            vDSP.divide(vDSP.add(vDSP.add(m(x, cov[0]), m(y, cov[1])), m(z, cov[2])), det)
        }
        let a = [row(c00, c01, c02), row(c01, c11, c12), row(c02, c12, c22)]
        let b = minus(mP, vDSP.add(vDSP.add(m(a[0], mI[0]), m(a[1], mI[1])), m(a[2], mI[2])))
        var q = mean(b)
        for c in 0..<3 { q = vDSP.add(q, m(mean(a[c]), I[c])) }
        // (q − ½) · contrast + ½, kept to 0...1, as 0...255.
        let steep = vDSP.add(0.5, vDSP.multiply(contrast, vDSP.add(-0.5, q)))
        let clipped = vDSP.clip(steep, to: 0...1)
        return scaled(GrayImage(width: w, height: h, values: vDSP.multiply(255, clipped)), width, height)
    }

    /// `image` resampled to `w` × `h` (vImage's Lanczos, kept to 0...255).
    static func scaled(_ image: GrayImage, _ w: Int, _ h: Int) -> GrayImage {
        guard w != image.width || h != image.height else { return image }
        var source = image.values, out = [Float](repeating: 0, count: w * h)
        source.withUnsafeMutableBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                var s = vImage_Buffer(data: src.baseAddress, height: vImagePixelCount(image.height), width: vImagePixelCount(image.width),
                                      rowBytes: image.width * 4)
                var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
                _ = vImageScale_PlanarF(&s, &d, nil, vImage_Flags(kvImageHighQualityResampling))
            }
        }
        return GrayImage(width: w, height: h, values: vDSP.clip(out, to: 0...255))
    }

    /// The mean over a (2r + 1)² square around each pixel; past the image's edge its edge pixels repeat.
    /// Running sums along the rows, then along the columns (by transposing): the cost doesn't grow with `r`.
    static func box(_ x: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        let rows = boxRows(x, w, h, r)
        var t = [Float](repeating: 0, count: w * h), back = t
        vDSP_mtrans(rows, 1, &t, 1, vDSP_Length(w), vDSP_Length(h))
        let cols = boxRows(t, h, w, r)
        vDSP_mtrans(cols, 1, &back, 1, vDSP_Length(h), vDSP_Length(w))
        return back
    }

    /// The mean over 2r + 1 neighbours along each of `h` rows of `w`, the row's ends repeated past its edge.
    static func boxRows(_ x: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        let n = 2 * r + 1, padded = w + 2 * r + 1
        var row = [Float](repeating: 0, count: padded), sums = row
        var out = [Float](repeating: 0, count: w * h)
        var one: Float = 1
        x.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                row.withUnsafeMutableBufferPointer { pr in
                    sums.withUnsafeMutableBufferPointer { ps in
                        for y in 0..<h {
                            let line = src.baseAddress! + y * w
                            // [0, first × r, the row, last × r]: sums[k + n] − sums[k] is the mean's numerator at k.
                            pr[0] = 0
                            vDSP_vfill(line, pr.baseAddress! + 1, 1, vDSP_Length(r))
                            (pr.baseAddress! + 1 + r).update(from: line, count: w)
                            vDSP_vfill(line + w - 1, pr.baseAddress! + 1 + r + w, 1, vDSP_Length(r))
                            vDSP_vrsum(pr.baseAddress!, 1, &one, ps.baseAddress!, 1, vDSP_Length(padded))
                            // vrsum leaves its first element at 0 and adds from the second, which the leading 0 matches.
                            vDSP_vsub(ps.baseAddress!, 1, ps.baseAddress! + n, 1, dst.baseAddress! + y * w, 1, vDSP_Length(w))
                        }
                    }
                }
            }
        }
        return vDSP.divide(out, Float(n))
    }
}
