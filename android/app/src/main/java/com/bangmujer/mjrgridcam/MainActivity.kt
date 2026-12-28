package com.bangmujer.mjrgridcam

import android.Manifest
import android.app.AlertDialog
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.view.Gravity
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.GridLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : ComponentActivity() {

    private val photos = arrayOfNulls<GridPhoto>(6)
    private var activeIndex = 0
    private var label = ""
    private var flashMode = ImageCapture.FLASH_MODE_OFF
    private var lensFacing = CameraSelector.LENS_FACING_BACK
    private var imageCapture: ImageCapture? = null
    private var camera: Camera? = null
    private var zoomRatio = 1f
    private var capturing = false

    private lateinit var previewView: PreviewView
    private lateinit var statusText: TextView
    private lateinit var bannerText: TextView
    private lateinit var flashButton: Button
    private lateinit var doneButton: Button
    private lateinit var shutterButton: Button
    private val cellFrames = mutableListOf<FrameLayout>()
    private val cellViews = mutableListOf<PhotoCellView>()

    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    private val permissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            if (granted) {
                statusText.visibility = View.GONE
                startCamera()
            } else {
                statusText.text =
                    "Izin kamera ditolak.\nKamu tetap bisa isi sel dari Galeri,\natau aktifkan izin kamera di Pengaturan."
                statusText.visibility = View.VISIBLE
            }
        }

    private val galleryLauncher =
        registerForActivityResult(ActivityResultContracts.GetContent()) { uri ->
            if (uri != null) loadFromGallery(uri)
        }

    // Bar atas: tandai sampai 6 foto sekaligus.
    private val multiGalleryLauncher =
        registerForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(6)) { uris ->
            if (uris.isNotEmpty()) loadMultipleFromGallery(uris)
        }

    private var editorOpen = false

    private val scaleDetector by lazy {
        ScaleGestureDetector(this, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
            override fun onScale(detector: ScaleGestureDetector): Boolean {
                val cam = camera ?: return true
                val maxZoom = cam.cameraInfo.zoomState.value?.maxZoomRatio ?: 1f
                zoomRatio = (zoomRatio * detector.scaleFactor).coerceIn(1f, maxZoom)
                cam.cameraControl.setZoomRatio(zoomRatio)
                return true
            }
        })
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        // Saat editor foto terbuka, pinch untuk foto, bukan zoom kamera.
        if (!editorOpen && ev.pointerCount > 1) scaleDetector.onTouchEvent(ev)
        return super.dispatchTouchEvent(ev)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val ui = buildUi()
        // Jaga bar atas/bawah tidak ketutup status/navigation bar.
        ui.setOnApplyWindowInsetsListener { view, insets ->
            view.setPadding(0, insets.systemWindowInsetTop, 0, insets.systemWindowInsetBottom)
            insets
        }
        setContentView(ui)
        refreshCells()
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
            == PackageManager.PERMISSION_GRANTED
        ) {
            startCamera()
        } else {
            statusText.text = "Meminta izin kamera…"
            statusText.visibility = View.VISIBLE
            permissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        ioExecutor.shutdown()
    }

    // ---------- UI ----------

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun pillBackground(color: Int): GradientDrawable =
        GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(22).toFloat()
            setColor(color)
        }

    private fun barButton(text: String, onClick: () -> Unit): Button =
        Button(this).apply {
            this.text = text
            setTextColor(Color.WHITE)
            textSize = 14f
            isAllCaps = false
            background = pillBackground(Color.argb(170, 20, 20, 20))
            setPadding(dp(14), dp(8), dp(14), dp(8))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { setMargins(dp(4), 0, dp(4), 0) }
            setOnClickListener { onClick() }
        }

    private fun buildUi(): View {
        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }

        previewView = PreviewView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
        root.addView(previewView)

        statusText = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 16f
            gravity = Gravity.CENTER
            setPadding(dp(24), dp(24), dp(24), dp(24))
            visibility = View.GONE
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER
            )
        }
        root.addView(statusText)

        // Grid 2x3 di atas preview.
        val grid = GridLayout(this).apply {
            columnCount = 2
            rowCount = 3
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            ).apply {
                topMargin = dp(64)
                bottomMargin = dp(124)
            }
        }
        for (i in 0 until 6) {
            val image = PhotoCellView().apply {
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
            }
            val number = TextView(this).apply {
                text = (i + 1).toString()
                setTextColor(Color.WHITE)
                textSize = 13f
                setShadowLayer(4f, 0f, 1f, Color.BLACK)
                setPadding(dp(8), dp(4), dp(8), dp(4))
                layoutParams = FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    Gravity.TOP or Gravity.START
                )
            }
            // Tombol galeri per sel: impor gambar langsung ke sel ini.
            val galleryButton = Button(this).apply {
                text = "🖼"
                textSize = 15f
                setTextColor(Color.WHITE)
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.argb(150, 0, 0, 0))
                }
                setPadding(0, 0, 0, 0)
                contentDescription = "Impor dari galeri ke sel ${i + 1}"
                layoutParams = FrameLayout.LayoutParams(dp(40), dp(40), Gravity.BOTTOM or Gravity.END)
                    .apply { setMargins(0, 0, dp(6), dp(6)) }
                setOnClickListener {
                    activeIndex = i
                    refreshCells()
                    galleryLauncher.launch("image/*")
                }
            }
            val cell = FrameLayout(this).apply {
                addView(image)
                addView(number)
                addView(galleryButton)
                layoutParams = GridLayout.LayoutParams(
                    GridLayout.spec(i / 2, 1f),
                    GridLayout.spec(i % 2, 1f)
                ).apply {
                    width = 0
                    height = 0
                }
                setOnClickListener { onCellClicked(i) }
            }
            cellFrames.add(cell)
            cellViews.add(image)
            grid.addView(cell)
        }
        root.addView(grid)

        // Banner keterangan (pratinjau).
        bannerText = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 20f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            gravity = Gravity.CENTER
            setPadding(dp(22), dp(8), dp(22), dp(10))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(6).toFloat()
                setColor(Color.rgb(10, 35, 66))
                setStroke(dp(2), Color.rgb(220, 30, 45))
            }
            visibility = View.GONE
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or Gravity.CENTER_HORIZONTAL
            ).apply { topMargin = dp(64) }
        }
        root.addView(bannerText)

        // Bar atas.
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(8), dp(10), dp(8), dp(6))
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP
            )
        }
        flashButton = barButton("Flash: Off") { cycleFlash() }
        topBar.addView(flashButton)
        topBar.addView(barButton("Flip") { flipCamera() })
        topBar.addView(barButton("Galeri") {
            multiGalleryLauncher.launch(
                PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
            )
        })
        topBar.addView(barButton("Keterangan") { editLabel() })
        root.addView(topBar)

        // Bar bawah.
        val bottomBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(22))
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM
            )
        }
        bottomBar.addView(barButton("Reset") { confirmReset() })

        shutterButton = Button(this).apply {
            text = "●"
            setTextColor(Color.BLACK)
            textSize = 30f
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.WHITE)
                setStroke(dp(5), Color.argb(200, 255, 255, 255))
            }
            layoutParams = LinearLayout.LayoutParams(dp(84), dp(84)).apply {
                setMargins(dp(18), 0, dp(18), 0)
            }
            setOnClickListener { capturePhoto() }
        }
        // Spacer kiri/kanan supaya shutter di tengah.
        bottomBar.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        bottomBar.addView(shutterButton)
        bottomBar.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))

        doneButton = barButton("Selesai (0/6)") { showResult() }
        bottomBar.addView(doneButton)
        root.addView(bottomBar)

        return root
    }

    private fun refreshCells() {
        for (i in 0 until 6) {
            cellViews[i].photo = photos[i]
            cellFrames[i].background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                setColor(Color.TRANSPARENT)
                if (i == activeIndex) {
                    setStroke(dp(4), Color.rgb(255, 204, 0))
                } else {
                    setStroke(dp(1), Color.argb(160, 255, 255, 255))
                }
            }
            cellFrames[i].foreground = null
        }
        val filled = photos.count { it != null }
        doneButton.text = "Selesai ($filled/6)"
        doneButton.alpha = if (filled == 0) 0.45f else 1f
        shutterButton.alpha = if (filled == 6 && photos[activeIndex] != null) 0.45f else 1f
        if (label.isBlank()) {
            bannerText.visibility = View.GONE
        } else {
            bannerText.text = label
            bannerText.visibility = View.VISIBLE
        }
    }

    // ---------- Kamera ----------

    private fun startCamera() {
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            try {
                val provider = future.get()
                val preview = Preview.Builder().build().also {
                    it.setSurfaceProvider(previewView.surfaceProvider)
                }
                imageCapture = ImageCapture.Builder()
                    .setFlashMode(flashMode)
                    .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                    .build()
                val selector = CameraSelector.Builder()
                    .requireLensFacing(lensFacing)
                    .build()
                provider.unbindAll()
                camera = provider.bindToLifecycle(this, selector, preview, imageCapture)
                zoomRatio = 1f
                statusText.visibility = View.GONE
            } catch (e: Exception) {
                statusText.text = "Kamera tidak bisa dibuka: ${e.message}\nIsi sel dari Galeri saja."
                statusText.visibility = View.VISIBLE
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun flipCamera() {
        lensFacing = if (lensFacing == CameraSelector.LENS_FACING_BACK) {
            CameraSelector.LENS_FACING_FRONT
        } else {
            CameraSelector.LENS_FACING_BACK
        }
        startCamera()
    }

    private fun cycleFlash() {
        flashMode = when (flashMode) {
            ImageCapture.FLASH_MODE_OFF -> ImageCapture.FLASH_MODE_ON
            ImageCapture.FLASH_MODE_ON -> ImageCapture.FLASH_MODE_AUTO
            else -> ImageCapture.FLASH_MODE_OFF
        }
        imageCapture?.flashMode = flashMode
        flashButton.text = when (flashMode) {
            ImageCapture.FLASH_MODE_ON -> "Flash: On"
            ImageCapture.FLASH_MODE_AUTO -> "Flash: Auto"
            else -> "Flash: Off"
        }
    }

    private fun capturePhoto() {
        val capture = imageCapture
        if (capture == null) {
            toast("Kamera belum siap")
            return
        }
        if (capturing) return
        capturing = true
        val file = File(cacheDir, "capture_${System.currentTimeMillis()}.jpg")
        val options = ImageCapture.OutputFileOptions.Builder(file).build()
        capture.takePicture(
            options,
            ioExecutor,
            object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(output: ImageCapture.OutputFileResults) {
                    val bmp = decodeFileUpright(file)
                    file.delete()
                    runOnUiThread {
                        capturing = false
                        if (bmp != null) placePhoto(bmp) else toast("Gagal membaca foto")
                    }
                }

                override fun onError(exception: ImageCaptureException) {
                    runOnUiThread {
                        capturing = false
                        toast("Gagal jepret: ${exception.message}")
                    }
                }
            }
        )
    }

    private fun placePhoto(bmp: Bitmap) {
        placePhotoAt(bmp, activeIndex)
        val next = (1..6).map { (activeIndex + it) % 6 }.firstOrNull { photos[it] == null }
        if (next != null) activeIndex = next
        refreshCells()
        if (photos.all { it != null }) toast("6 foto lengkap — tekan Selesai")
    }

    private fun placePhotoAt(bmp: Bitmap, index: Int) {
        photos[index]?.bitmap?.recycle()
        photos[index] = GridPhoto(CollageComposer.downscale(bmp, 1600))
    }

    /** Isi berurutan mulai sel aktif, wrap-around, menimpa isi lama. */
    private fun placePhotos(bitmaps: List<Bitmap>) {
        if (bitmaps.isEmpty()) return
        val start = activeIndex
        bitmaps.take(6).forEachIndexed { offset, bmp ->
            placePhotoAt(bmp, (start + offset) % 6)
        }
        val last = (start + minOf(bitmaps.size, 6) - 1) % 6
        val next = (1..6).map { (last + it) % 6 }.firstOrNull { photos[it] == null }
        activeIndex = next ?: last
        refreshCells()
        if (photos.all { it != null }) toast("6 foto lengkap — tekan Selesai")
        else toast("${bitmaps.size} foto dimasukkan")
    }

    private fun onCellClicked(index: Int) {
        if (photos[index] == null) {
            activeIndex = index
            refreshCells()
            return
        }
        val items = arrayOf("Atur foto (zoom/geser)", "Foto ulang sel ini", "Ambil dari galeri", "Hapus foto")
        AlertDialog.Builder(this)
            .setTitle("Sel ${index + 1}")
            .setItems(items) { _, which ->
                when (which) {
                    0 -> editPhoto(index)
                    1 -> {
                        activeIndex = index
                        refreshCells()
                        toast("Jepret untuk mengganti foto sel ${index + 1}")
                    }
                    2 -> {
                        activeIndex = index
                        refreshCells()
                        galleryLauncher.launch("image/*")
                    }
                    3 -> {
                        photos[index]?.bitmap?.recycle()
                        photos[index] = null
                        activeIndex = index
                        refreshCells()
                    }
                }
            }
            .setNegativeButton("Batal", null)
            .show()
    }

    // ---------- Galeri / decode ----------

    private fun decodeGallery(uri: Uri): Bitmap? = try {
        val degrees = contentResolver.openInputStream(uri)?.use { stream ->
            exifDegrees(ExifInterface(stream).getAttributeInt(
                ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL
            ))
        } ?: 0f
        val raw = contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it)
        }
        raw?.let { CollageComposer.rotate(it, degrees) }
    } catch (e: Exception) {
        null
    }

    private fun loadFromGallery(uri: Uri) {
        ioExecutor.execute {
            val bmp = decodeGallery(uri)
            runOnUiThread {
                if (bmp != null) placePhoto(bmp) else toast("Gagal membuka gambar dari galeri")
            }
        }
    }

    private fun loadMultipleFromGallery(uris: List<Uri>) {
        ioExecutor.execute {
            val bitmaps = uris.take(6).mapNotNull { decodeGallery(it) }
            runOnUiThread {
                if (bitmaps.isNotEmpty()) placePhotos(bitmaps)
                else toast("Gagal membuka gambar dari galeri")
            }
        }
    }

    private fun decodeFileUpright(file: File): Bitmap? {
        val raw = BitmapFactory.decodeFile(file.absolutePath) ?: return null
        val degrees = try {
            exifDegrees(
                ExifInterface(file.absolutePath).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL
                )
            )
        } catch (e: Exception) {
            0f
        }
        // Kamera depan: hasil jepret tidak di-mirror, sesuai file aslinya.
        return CollageComposer.rotate(raw, degrees)
    }

    private fun exifDegrees(orientation: Int): Float = when (orientation) {
        ExifInterface.ORIENTATION_ROTATE_90 -> 90f
        ExifInterface.ORIENTATION_ROTATE_180 -> 180f
        ExifInterface.ORIENTATION_ROTATE_270 -> 270f
        else -> 0f
    }

    // ---------- Keterangan / reset / hasil ----------

    private fun editLabel() {
        val input = EditText(this).apply {
            hint = "Contoh: #9-B"
            setText(label)
            setSelection(text.length)
            setSingleLine()
        }
        AlertDialog.Builder(this)
            .setTitle("Keterangan di foto")
            .setView(input)
            .setPositiveButton("Simpan") { _, _ ->
                label = input.text.toString().trim()
                refreshCells()
            }
            .setNegativeButton("Batal", null)
            .show()
    }

    private fun confirmReset() {
        if (photos.all { it == null } && label.isBlank()) return
        AlertDialog.Builder(this)
            .setTitle("Reset semua?")
            .setMessage("Semua foto dan keterangan dihapus.")
            .setPositiveButton("Reset") { _, _ ->
                for (i in photos.indices) {
                    photos[i]?.bitmap?.recycle()
                    photos[i] = null
                }
                label = ""
                activeIndex = 0
                refreshCells()
            }
            .setNegativeButton("Batal", null)
            .show()
    }

    private fun showResult() {
        if (photos.all { it == null }) {
            toast("Isi minimal 1 foto dulu")
            return
        }
        val snapshot = photos.toList()
        val currentLabel = label
        ioExecutor.execute {
            val result = CollageComposer.compose(snapshot, currentLabel)
            runOnUiThread { showResultDialog(result) }
        }
    }

    private fun showResultDialog(result: Bitmap) {
        val image = ImageView(this).apply {
            setImageBitmap(result)
            adjustViewBounds = true
            scaleType = ImageView.ScaleType.FIT_CENTER
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(460)
            )
        }
        AlertDialog.Builder(this)
            .setTitle(if (label.isBlank()) "Hasil kolase" else "Hasil: $label")
            .setView(image)
            .setPositiveButton("Simpan") { _, _ -> saveResult(result) }
            .setNeutralButton("Bagikan") { _, _ -> shareResult(result) }
            .setNegativeButton("Tutup", null)
            .show()
    }

    private fun resultFileName(): String {
        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val safeLabel = label.replace(Regex("[^A-Za-z0-9_-]"), "")
        return if (safeLabel.isEmpty()) "GridCam_$stamp.jpg"
        else "GridCam_${safeLabel}_$stamp.jpg"
    }

    private fun saveResult(result: Bitmap) {
        ioExecutor.execute {
            val ok = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val values = ContentValues().apply {
                        put(MediaStore.Images.Media.DISPLAY_NAME, resultFileName())
                        put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                        put(
                            MediaStore.Images.Media.RELATIVE_PATH,
                            Environment.DIRECTORY_PICTURES + "/GridCam"
                        )
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values
                    ) ?: return@execute toastOnUi("Gagal menyimpan")
                    contentResolver.openOutputStream(uri)?.use { out ->
                        result.compress(Bitmap.CompressFormat.JPEG, 92, out)
                    }
                    values.clear()
                    values.put(MediaStore.Images.Media.IS_PENDING, 0)
                    contentResolver.update(uri, values, null, null)
                    true
                } else {
                    val dir = File(
                        getExternalFilesDir(Environment.DIRECTORY_PICTURES), "GridCam"
                    ).apply { mkdirs() }
                    FileOutputStream(File(dir, resultFileName())).use { out ->
                        result.compress(Bitmap.CompressFormat.JPEG, 92, out)
                    }
                    true
                }
            } catch (e: Exception) {
                false
            }
            toastOnUi(if (ok) "Tersimpan di Galeri (Pictures/GridCam)" else "Gagal menyimpan")
        }
    }

    private fun shareResult(result: Bitmap) {
        ioExecutor.execute {
            try {
                val dir = File(cacheDir, "shared").apply { mkdirs() }
                val file = File(dir, resultFileName())
                FileOutputStream(file).use { out ->
                    result.compress(Bitmap.CompressFormat.JPEG, 92, out)
                }
                val uri = FileProvider.getUriForFile(
                    this, "$packageName.fileprovider", file
                )
                runOnUiThread {
                    val intent = Intent(Intent.ACTION_SEND).apply {
                        type = "image/jpeg"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(Intent.createChooser(intent, "Bagikan kolase"))
                }
            } catch (e: Exception) {
                toastOnUi("Gagal membagikan: ${e.message}")
            }
        }
    }

    // ---------- Atur foto per sel ----------

    private fun editPhoto(index: Int) {
        val photo = photos[index] ?: return
        val editor = PhotoEditorView(photo)
        val hint = TextView(this).apply {
            text = "Cubit untuk zoom, geser untuk atur posisi"
            setTextColor(Color.DKGRAY)
            textSize = 13f
            gravity = Gravity.CENTER
            setPadding(dp(12), dp(8), dp(12), dp(4))
        }
        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(8), dp(4), dp(8), dp(8))
        }
        buttons.addView(barButton("Pas") { editor.applyFit() })
        buttons.addView(barButton("Penuh") { editor.applyFull() })
        buttons.addView(barButton("Reset") { editor.resetToInitial() })
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(editor, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT
            ))
            addView(hint)
            addView(buttons)
        }
        editorOpen = true
        AlertDialog.Builder(this)
            .setTitle("Atur foto sel ${index + 1}")
            .setView(container)
            .setPositiveButton("Simpan") { _, _ ->
                photo.scale = editor.workScale
                photo.offsetX = editor.workOffsetX
                photo.offsetY = editor.workOffsetY
                refreshCells()
            }
            .setNegativeButton("Batal", null)
            .setOnDismissListener { editorOpen = false }
            .show()
    }

    /** Sel grid: foto digambar dengan transform, latar hitam, kosong transparan. */
    private inner class PhotoCellView : View(this@MainActivity) {
        var photo: GridPhoto? = null
            set(value) {
                field = value
                invalidate()
            }
        private val bgPaint = Paint().apply { color = Color.BLACK }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val current = photo ?: return
            val dst = RectF(0f, 0f, width.toFloat(), height.toFloat())
            canvas.drawRect(dst, bgPaint)
            CollageComposer.drawTransformed(
                canvas, current.bitmap, current.scale, current.offsetX, current.offsetY, dst
            )
        }
    }

    /** Editor bingkai 1,2:1 — pinch zoom + drag geser, nilai kerja terpisah. */
    private inner class PhotoEditorView(photo: GridPhoto) : View(this@MainActivity) {
        private val bitmap = photo.bitmap
        private val initialScale = photo.scale
        private val initialOffsetX = photo.offsetX
        private val initialOffsetY = photo.offsetY
        var workScale = photo.scale
            private set
        var workOffsetX = photo.offsetX
            private set
        var workOffsetY = photo.offsetY
            private set

        private val bgPaint = Paint().apply { color = Color.BLACK }
        private var lastX = 0f
        private var lastY = 0f

        private val pinchDetector = ScaleGestureDetector(
            this@MainActivity,
            object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
                override fun onScale(detector: ScaleGestureDetector): Boolean {
                    val minScale = CollageComposer.fitScale(bitmap)
                    workScale = (workScale * detector.scaleFactor).coerceIn(minScale, 4f)
                    invalidate()
                    return true
                }
            }
        )

        fun applyFit() {
            workScale = CollageComposer.fitScale(bitmap)
            workOffsetX = 0f
            workOffsetY = 0f
            invalidate()
        }

        fun applyFull() {
            workScale = 1f
            workOffsetX = 0f
            workOffsetY = 0f
            invalidate()
        }

        fun resetToInitial() {
            workScale = initialScale
            workOffsetX = initialOffsetX
            workOffsetY = initialOffsetY
            invalidate()
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val w = MeasureSpec.getSize(widthMeasureSpec).takeIf { it > 0 } ?: dp(320)
            setMeasuredDimension(w, (w / 1.2f).toInt())
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val dst = RectF(0f, 0f, width.toFloat(), height.toFloat())
            canvas.drawRect(dst, bgPaint)
            CollageComposer.drawTransformed(
                canvas, bitmap, workScale, workOffsetX, workOffsetY, dst
            )
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            pinchDetector.onTouchEvent(event)
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    lastX = event.x
                    lastY = event.y
                    parent?.requestDisallowInterceptTouchEvent(true)
                }
                MotionEvent.ACTION_POINTER_DOWN -> {
                    // Pinch mulai: jangan drag.
                    lastX = event.x
                    lastY = event.y
                }
                MotionEvent.ACTION_MOVE -> {
                    if (event.pointerCount == 1 && !pinchDetector.isInProgress) {
                        if (width > 0 && height > 0) {
                            workOffsetX = (workOffsetX + (event.x - lastX) / width)
                                .coerceIn(-0.6f, 0.6f)
                            workOffsetY = (workOffsetY + (event.y - lastY) / height)
                                .coerceIn(-0.6f, 0.6f)
                            invalidate()
                        }
                    }
                    lastX = event.x
                    lastY = event.y
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    parent?.requestDisallowInterceptTouchEvent(false)
                    performClick()
                }
            }
            return true
        }

        override fun performClick(): Boolean {
            super.performClick()
            return true
        }
    }

    private fun toast(message: String) {
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
    }

    private fun toastOnUi(message: String) {
        runOnUiThread { toast(message) }
    }
}
