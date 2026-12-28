package com.bangmujer.mjrgridcam

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface

/** Foto satu sel + transform ala IG. Offset ternormalisasi ke ukuran sel. */
class GridPhoto(
    val bitmap: Bitmap,
    var scale: Float = 1f,
    var offsetX: Float = 0f,
    var offsetY: Float = 0f
)

/**
 * Menyusun 6 foto jadi kolase 2x3 (1920x2400) dengan banner keterangan
 * navy-merah di atas tengah.
 */
object CollageComposer {
    const val WIDTH = 1920
    const val HEIGHT = 2400
    private const val COLS = 2
    private const val ROWS = 3
    private const val GAP = 6f
    private val NAVY = Color.rgb(10, 35, 66)
    private val RED = Color.rgb(220, 30, 45)

    fun compose(photos: List<GridPhoto?>, label: String): Bitmap {
        val out = Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        canvas.drawColor(Color.WHITE)

        val cellW = WIDTH / COLS.toFloat()
        val cellH = HEIGHT / ROWS.toFloat()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

        for (i in 0 until COLS * ROWS) {
            val col = i % COLS
            val row = i / COLS
            val dst = RectF(col * cellW, row * cellH, (col + 1) * cellW, (row + 1) * cellH)
            val photo = photos.getOrNull(i)
            paint.color = Color.BLACK
            paint.style = Paint.Style.FILL
            canvas.drawRect(dst, paint)
            if (photo != null) {
                drawTransformed(canvas, photo.bitmap, photo.scale, photo.offsetX, photo.offsetY, dst)
            }
        }

        // Celah putih antar sel.
        paint.color = Color.WHITE
        paint.style = Paint.Style.FILL
        canvas.drawRect(cellW - GAP / 2, 0f, cellW + GAP / 2, HEIGHT.toFloat(), paint)
        for (r in 1 until ROWS) {
            val y = r * cellH
            canvas.drawRect(0f, y - GAP / 2, WIDTH.toFloat(), y + GAP / 2, paint)
        }

        val text = label.trim()
        if (text.isNotEmpty()) drawBanner(canvas, text)
        return out
    }

    /** Skala "pas" (seluruh foto terlihat) relatif terhadap aspect-fill. */
    fun fitScale(bitmap: Bitmap): Float {
        val cellW = WIDTH / COLS.toFloat()
        val cellH = HEIGHT / ROWS.toFloat()
        val fit = minOf(cellW / bitmap.width, cellH / bitmap.height)
        val fill = maxOf(cellW / bitmap.width, cellH / bitmap.height)
        return fit / fill
    }

    /**
     * Gambar bitmap ke dst dengan semantik transform GridPhoto:
     * scale=1 aspect-fill tengah, pusat digeser offset*ukuran dst, clip dst.
     */
    fun drawTransformed(
        canvas: Canvas,
        bitmap: Bitmap,
        scale: Float,
        offsetX: Float,
        offsetY: Float,
        dst: RectF
    ) {
        val base = maxOf(dst.width() / bitmap.width, dst.height() / bitmap.height)
        val w = bitmap.width * base * scale
        val h = bitmap.height * base * scale
        val cx = dst.centerX() + offsetX * dst.width()
        val cy = dst.centerY() + offsetY * dst.height()
        val rect = RectF(cx - w / 2f, cy - h / 2f, cx + w / 2f, cy + h / 2f)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.save()
        canvas.clipRect(dst)
        canvas.drawBitmap(bitmap, null, rect, paint)
        canvas.restore()
    }

    private fun drawBanner(canvas: Canvas, text: String) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        // Strip merah di tepi atas.
        paint.color = RED
        paint.style = Paint.Style.FILL
        canvas.drawRect(0f, 0f, WIDTH.toFloat(), 18f, paint)

        // Trapesium navy menggantung dari atas tengah.
        val cx = WIDTH / 2f
        val topHalf = 430f
        val bottomHalf = 355f
        val bannerH = 195f
        val path = Path().apply {
            moveTo(cx - topHalf, 0f)
            lineTo(cx + topHalf, 0f)
            lineTo(cx + bottomHalf, bannerH)
            lineTo(cx - bottomHalf, bannerH)
            close()
        }
        paint.color = NAVY
        canvas.drawPath(path, paint)
        paint.color = RED
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 10f
        canvas.drawPath(path, paint)

        // Teks putih bold, menyusut sampai muat.
        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            textAlign = Paint.Align.CENTER
        }
        var size = 112f
        textPaint.textSize = size
        val maxWidth = bottomHalf * 2 - 70f
        while (textPaint.measureText(text) > maxWidth && size > 36f) {
            size -= 6f
            textPaint.textSize = size
        }
        val fm = textPaint.fontMetrics
        val baseline = bannerH / 2f - (fm.ascent + fm.descent) / 2f
        canvas.drawText(text, cx, baseline, textPaint)
    }

    /** Kecilkan bitmap supaya sisi terpanjang <= maxSide. */
    fun downscale(bmp: Bitmap, maxSide: Int): Bitmap {
        val longest = maxOf(bmp.width, bmp.height)
        if (longest <= maxSide) return bmp
        val scale = maxSide.toFloat() / longest
        val w = (bmp.width * scale).toInt().coerceAtLeast(1)
        val h = (bmp.height * scale).toInt().coerceAtLeast(1)
        val scaled = Bitmap.createScaledBitmap(bmp, w, h, true)
        if (scaled !== bmp) bmp.recycle()
        return scaled
    }

    fun rotate(bmp: Bitmap, degrees: Float): Bitmap {
        if (degrees == 0f) return bmp
        val matrix = android.graphics.Matrix().apply { postRotate(degrees) }
        val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
        if (rotated !== bmp) bmp.recycle()
        return rotated
    }
}
