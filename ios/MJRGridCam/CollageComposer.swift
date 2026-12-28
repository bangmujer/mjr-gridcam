import UIKit

extension UIImage {
    /// Menggambar ulang gambar dalam orientasi tegak (.up) supaya
    /// crop dan komposisi sesudahnya tidak perlu memikirkan EXIF.
    func normalizedUpright() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}


/// Satu foto di sel grid beserta transform-nya (atur foto ala IG).
/// scale = 1 berarti aspect-fill tengah (perilaku awal); scale lebih
/// kecil menampilkan lebih banyak foto (mode Pas), lebih besar zoom.
/// offset ternormalisasi terhadap lebar/tinggi sel: pusat gambar
/// digeser offsetX*lebarSel, offsetY*tinggiSel dari pusat sel.
struct GridPhoto {
    var image: UIImage
    var scale: CGFloat = 1
    var offsetX: CGFloat = 0
    var offsetY: CGFloat = 0

    /// Scale saat seluruh foto terlihat utuh di sel (mode Pas),
    /// relatif terhadap aspect-fill. Sel kolase 960x800.
    var fitScale: CGFloat {
        let iw = max(image.size.width, 1)
        let ih = max(image.size.height, 1)
        let fill = max(960 / iw, 800 / ih)
        let fit = min(960 / iw, 800 / ih)
        return fit / fill
    }
}

/// Menyusun 6 foto jadi satu kolase 1920x2400 (grid 2x3),
/// tiap sel 960x800 crop tengah (aspect fill), celah putih 6px
/// di garis antar sel, sel kosong hitam, plus banner keterangan
/// trapesium navy-merah menggantung di atas tengah bila ada label.
enum CollageComposer {
    static let canvasSize = CGSize(width: 1920, height: 2400)
    static let cellSize = CGSize(width: 960, height: 800)
    static let gapWidth: CGFloat = 6

    private static let navy = UIColor(red: 10.0 / 255.0, green: 35.0 / 255.0, blue: 66.0 / 255.0, alpha: 1)
    private static let bannerRed = UIColor(red: 0.85, green: 0.05, blue: 0.15, alpha: 1)

    static func compose(photos: [GridPhoto?], label: String) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)

        return renderer.image { context in
            let cgContext = context.cgContext

            // Latar hitam: sel kosong tampil hitam.
            cgContext.setFillColor(UIColor.black.cgColor)
            cgContext.fill(CGRect(origin: .zero, size: canvasSize))

            for index in 0..<6 {
                let column = index % 2
                let row = index / 2
                let cellRect = CGRect(
                    x: CGFloat(column) * cellSize.width,
                    y: CGFloat(row) * cellSize.height,
                    width: cellSize.width,
                    height: cellSize.height
                )
                if index < photos.count, let photo = photos[index] {
                    drawTransformed(photo, in: cellRect, context: cgContext)
                }
            }

            drawGaps(context: cgContext)

            let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedLabel.isEmpty {
                drawBanner(label: trimmedLabel, context: cgContext)
            }
        }
    }

    /// Gambar satu sel dengan transform foto: latar hitam, clip ke
    /// sel, ukuran dasar aspect-fill dikali scale, pusat digeser
    /// offset ternormalisasi. Semantik sama persis dengan preview
    /// di GridCellView/editor (WYSIWYG).
    private static func drawTransformed(_ photo: GridPhoto, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.setFillColor(UIColor.black.cgColor)
        context.fill(rect)
        context.clip(to: rect)

        let imageSize = photo.image.size
        if imageSize.width > 0, imageSize.height > 0 {
            let base = max(rect.width / imageSize.width, rect.height / imageSize.height)
            let drawSize = CGSize(
                width: imageSize.width * base * photo.scale,
                height: imageSize.height * base * photo.scale
            )
            let center = CGPoint(
                x: rect.midX + photo.offsetX * rect.width,
                y: rect.midY + photo.offsetY * rect.height
            )
            let drawRect = CGRect(
                x: center.x - drawSize.width / 2,
                y: center.y - drawSize.height / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            photo.image.draw(in: drawRect)
        }
        context.restoreGState()
    }

    private static func drawGaps(context: CGContext) {
        context.setFillColor(UIColor.white.cgColor)
        // Garis vertikal tengah.
        context.fill(CGRect(
            x: cellSize.width - gapWidth / 2,
            y: 0,
            width: gapWidth,
            height: canvasSize.height
        ))
        // Garis horizontal antar baris.
        for row in 1...2 {
            context.fill(CGRect(
                x: 0,
                y: CGFloat(row) * cellSize.height - gapWidth / 2,
                width: canvasSize.width,
                height: gapWidth
            ))
        }
    }

    private static func drawBanner(label: String, context: CGContext) {
        // Strip merah di tepi atas, selebar kanvas.
        let stripHeight: CGFloat = 16
        context.setFillColor(bannerRed.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: canvasSize.width, height: stripHeight))

        // Ukuran font menyesuaikan panjang label.
        let maxBannerWidth: CGFloat = 1500
        let horizontalPadding: CGFloat = 150
        var fontSize: CGFloat = 96
        var font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        var textSize = (label as NSString).size(withAttributes: [.font: font])
        while textSize.width + horizontalPadding > maxBannerWidth, fontSize > 40 {
            fontSize -= 6
            font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
            textSize = (label as NSString).size(withAttributes: [.font: font])
        }

        let bannerWidth = min(max(textSize.width + horizontalPadding, 560), maxBannerWidth)
        let bannerHeight: CGFloat = 175
        let slant: CGFloat = 72
        let centerX = canvasSize.width / 2
        let left = centerX - bannerWidth / 2
        let right = centerX + bannerWidth / 2

        // Trapesium menggantung dari tepi atas: sisi atas lebih
        // lebar, sisi bawah lebih sempit (miring ke dalam).
        let path = UIBezierPath()
        path.move(to: CGPoint(x: left, y: 0))
        path.addLine(to: CGPoint(x: right, y: 0))
        path.addLine(to: CGPoint(x: right - slant, y: bannerHeight))
        path.addLine(to: CGPoint(x: left + slant, y: bannerHeight))
        path.close()

        context.saveGState()
        navy.setFill()
        path.fill()
        bannerRed.setStroke()
        path.lineWidth = 10
        path.stroke()
        context.restoreGState()

        // Teks putih bold di tengah banner.
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white,
            .paragraphStyle: paragraph
        ]
        let textRect = CGRect(
            x: left,
            y: (bannerHeight - textSize.height) / 2,
            width: bannerWidth,
            height: textSize.height
        )
        (label as NSString).draw(in: textRect, withAttributes: attributes)
    }
}
