# MJR GridCam

Kamera grid 2×3 native — SwiftUI (iOS) + Kotlin/CameraX (Android).
Jepret 6 foto berurutan ke dalam grid, tambah keterangan (mis. `#9-B`)
sebagai banner di atas hasil, lalu simpan / bagikan satu JPG kolase.

## Fitur

- Grid 2 kolom × 3 baris di atas preview kamera, sel aktif ditandai kuning
- Jepret berurutan, otomatis pindah ke sel kosong berikutnya
- Setiap sel bisa dipilih sendiri: tap sel kosong untuk kamera di sel itu,
  ikon galeri di pojok tiap sel untuk impor gambar langsung ke sel tersebut,
  tap sel terisi untuk foto ulang / ganti dari galeri / hapus
- Flash (off/on/auto), kamera depan/belakang, pinch zoom (Android)
- Keterangan bebas tampil sebagai banner navy-merah di atas tengah hasil
- Export kolase 1920×2400 JPG, simpan ke galeri / bagikan
- Full offline, tanpa akun, tanpa backend

## Build

GitHub Actions (`.github/workflows/build.yml`) membangun:

- **IPA** unsigned (TrollStore) dari `ios/` — XcodeGen + xcodebuild, macos-15
- **APK** release (minified, arm64-v8a + armeabi-v7a) dari `android/` — Gradle 8.9

Keduanya diterbitkan ke GitHub Release versi + rolling `latest`.

Bundle/application ID: `com.bangmujer.mjrgridcam` · Versi 0.1.0

— MJR
