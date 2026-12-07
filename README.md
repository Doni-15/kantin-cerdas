# Kantin Cerdas

Aplikasi mobile Android dan REST API untuk pemesanan makanan kantin kampus di area layanan Universitas Sumatera Utara (USU). Kantin Cerdas dirancang untuk mengurangi antrean pemesanan di jam sibuk melalui mekanisme pesan dari aplikasi, pantau status persiapan secara realtime, lalu ambil langsung di kantin dengan pembayaran tunai saat serah terima.

- **Versi aplikasi Flutter:** `2.0.3+7` (`app/pubspec.yaml` saat peninjauan)
- **Target versi hotfix Markdown:** `2.0.4+8` (belum dipublikasikan)
- **Versi paket backend Dart Shelf:** `2.0.2` (`server/backend/pubspec.yaml`)
- **Versi runtime backend hosted:** `2.0.3` (Railway, lingkungan `staging`)
- **Repository:** `Doni-15/kantin-cerdas` (branch utama: `main`)
- **Distribusi APK:** [GitHub Releases](https://github.com/Doni-15/kantin-cerdas/releases)

> **Status rilis:** APK `2.0.3+7` telah dipublikasikan pada 7 Desember 2026 melalui CI/CD. Hotfix Markdown menargetkan `2.0.4+8`; versi pada `main` saat peninjauan masih `2.0.3+7` dan harus diselaraskan sebelum CD. APK hotfix belum dipublikasikan. Distribusi ditujukan untuk QA tim dan demonstrasi, bukan klaim penerimaan produksi akhir.

---

## Fitur Utama

Satu aplikasi Android melayani tiga peran dengan otorisasi penuh di sisi server.

### Customer
- **Autentikasi & Akun:** Registrasi 2 langkah (identitas dan foto profil wajib), verifikasi email, login email/password, pemulihan password, pengubahan email/password aman, serta login Google OAuth PKCE (*opt-in*).
- **Katalog & Pencarian:** Daftar kantin terbit di beranda (termasuk status buka/tutup), detail kantin, pencarian menu per kantin, dan pencarian global lintas kantin serta menu.
- **Keranjang & Checkout Tunai:** Keranjang terbatas satu kantin per transaksi, checkout idempotent dengan pemeriksaan ulang harga/ketersediaan/status kantin secara atomik di database, serta pemulihan hasil checkout apabila koneksi terputus.
- **Pesanan & Pengambilan:** Daftar pesanan aktif dan riwayat 6 status terminal (`Selesai`, `Dibatalkan`, `Ditolak`, `Gagal Dipenuhi`, `Tidak Diambil`, `Gagal Diambil`), sinkronisasi status via Server-Sent Events (SSE) dan fallback REST, dukungan push notification Android untuk perubahan pesanan, serta barcode Code 128 yang hanya tampil saat status `Siap Diambil`.
- **Pengajuan Owner:** Pengajuan peningkatan peran menjadi Pemilik Kantin langsung dari profil (diblokir apabila masih memiliki pesanan aktif).
- **Asisten AI Bow Wow (*opt-in / fail-closed*):** Percakapan kuliner dan rekomendasi menu berbasis katalog nyata melalui Google Gemini native function calling (6 retrieval tools read-only), manajemen multi-percakapan (buat percakapan baru, riwayat terkelompok per tanggal WIB, ubah judul, hapus, pencarian riwayat server-side, paginasi), serta kuota 4.000 user-visible tokens per Customer per hari (reset 00.00 WIB). Respons Assistant (live maupun historis) mendukung Markdown, termasuk teks tebal/miring, heading, daftar, paragraf, kode dan tabel, dengan tema light/dark. Pesan Customer tetap plain text. Gambar Markdown diblokir, tautan tidak interaktif, dan HTML aktif tidak dieksekusi. Apabila layanan AI tidak aktif, mengalami gangguan, atau kuota habis, pengguna dapat beralih ke Pencarian Kantin utama tanpa legacy conversational fallback.

### Owner
- **Manajemen Kantin & Menu:** Pembuatan profil kantin (1 Owner maksimal 1 kantin), publikasi awal (dimulai dalam keadaan `Tutup`), kendali buka/tutup manual, jadwal operasional informatif, pengelolaan kategori menu (hanya dapat dihapus jika benar-benar kosong termasuk arsip), serta tambah/ubah/arsip/pulihkan menu.
- **Pengelolaan Pesanan & Serah Terima:** Dashboard operasional jumlah pesanan aktif per status, terima/tolak pesanan (dengan alasan wajib), tandai `Siap Diambil`, catat `Gagal Dipenuhi`, `Tidak Diambil`, atau `Gagal Diambil`, serta konfirmasi serah terima tunai (`Selesai` dan `Lunas` secara atomik).
- **Pemindaian Pengambilan & Mode Customer:** Pemindai kamera barcode Code 128 dan pencarian nomor pesanan manual untuk identifikasi pesanan milik kantin sendiri, serta opsi beralih ke tampilan Customer. Push notification Android mendukung pemberitahuan pesanan baru dan pembatalan pesanan.

### Admin
- **Dashboard & Review Pengajuan:** Ringkasan operasional pengguna, pengajuan pending, kantin, dan akun nonaktif, serta review manual pengajuan Owner (dengan indikator pesanan aktif dan alasan penolakan wajib).
- **Pengelolaan Pengguna & Pengawasan Kantin:** Aktivasi dan penonaktifan akun beserta alasan dan audit log (melarang penonaktifan akun yang memiliki pesanan aktif, self-deactivation, dan penonaktifan Admin terakhir), serta pengawasan daftar dan detail kantin secara read-only.

### Ringkasan Kesiapan Fitur & Integrasi

| Komponen / Integrasi | Status di Source Code | Status Default Runtime | Catatan Kesiapan |
| :--- | :--- | :--- | :--- |
| Auth Email/Password, Katalog, Keranjang, Checkout, Owner, Admin | Tersedia | Aktif | Memerlukan konfigurasi Supabase & SMTP sesuai lingkungan |
| Realtime Pesanan via SSE + REST Fallback | Tersedia | Aktif | Berjalan penuh tanpa ketergantungan FCM |
| Google Sign-In OAuth PKCE | Tersedia | Nonaktif (*opt-in*) | Flag diaktifkan pada APK distribusi QA; verifikasi alur hosted A1–A4 tetap diperlukan sebelum produksi |
| Asisten AI Bow Wow (Google Gemini) | Tersedia | Nonaktif (*fail-closed*) | Diaktifkan pada Railway staging; inferensi langsung dan follow-up telah berhasil diuji. Bergantung pada kapasitas provider dan kuota. Keenam gerbang aktivasi tetap berlaku |
| Rendering Markdown Bow Wow | Hotfix di `main` | Aktif pada build hotfix | 9 targeted widget tests dilaporkan lulus; penerimaan visual Android fisik dan distribusi hotfix belum selesai |
| Supabase Realtime Broadcast | Tersedia | Nonaktif (*opt-in*) | Dikendalikan `REALTIME_SUPABASE_BROADCAST_ENABLED`; SSE + REST tetap aktif tanpa flag ini |
| Push Notification Android (FCM HTTP v1) | Tersedia | Nonaktif (*opt-in*) | FCM dan worker diaktifkan di Railway staging menggunakan service account lintas proyek; APK `2.0.3+7` dibangun dengan FCM aktif. Registrasi perangkat fisik HTTP 200 teramati; push delivery dan isolasi antar akun belum diterima secara end-to-end |
| Skema & 14 Migrasi Database PostgreSQL | Tersedia | Terverifikasi di produksi | Seluruh 14 migrasi (termasuk patch kompatibilitas PostgreSQL 17) telah diterapkan ke Supabase production (`17.12`, Supabase CLI `3.5.0`) |

---

## Unduh Aplikasi

APK distribusi Android bertanda tangan tersedia di [GitHub Releases](https://github.com/Doni-15/kantin-cerdas/releases).

| Artefak | Versi / status |
| :--- | :--- |
| [Kantin Cerdas APK](https://github.com/Doni-15/kantin-cerdas/releases/download/qa-v2.0.3-build-7/kantin-cerdas-2.0.3-7.apk) | `2.0.3+7` — 7 Desember 2026, sekitar 78 MB |
| [SHA256SUMS.txt](https://github.com/Doni-15/kantin-cerdas/releases/download/qa-v2.0.3-build-7/SHA256SUMS.txt) | Checksum APK untuk verifikasi integritas |
| Hotfix Markdown | Target `2.0.4+8`; belum dipublikasikan saat peninjauan |

Verifikasi checksum setelah mengunduh APK dan `SHA256SUMS.txt` pada direktori yang sama:

```bash
sha256sum -c SHA256SUMS.txt
```

Instal APK melalui perangkat Android. Jika memperbarui aplikasi lama dengan application ID dan sertifikat signing yang sama, gunakan mekanisme update Android tanpa menghapus data aplikasi terlebih dahulu.

## Desain Antarmuka (UI/UX)

Desain antarmuka Kantin Cerdas mencakup tata letak, komponen
visual, navigasi, dan alur interaksi pengguna untuk Customer,
Owner, dan Admin.

Dokumentasi desain dapat diakses melalui tautan berikut:

[Mockup Kantin Cerdas — Figma](https://www.figma.com/design/0b2Hc531lgqN36I5iDiQL9/Mockup-Kantin-Cerdas)

---

## Arsitektur Sistem

Aplikasi Flutter tidak mengakses database maupun API pihak ketiga berisiko secara langsung. Seluruh validasi sesi, aturan bisnis, transaksi atomik, akses media privat, dan pemanggilan LLM dipusatkan pada backend modular monolith Dart Shelf.

```mermaid
flowchart LR
    App["Flutter Android App\n(Riverpod + GoRouter)"]
    Shelf["Dart Shelf Backend\n(Modular Monolith / Railway)"]
    PG["Supabase PostgreSQL 17\n(RLS + RPC + ai_context)"]
    Auth["Supabase Auth\n(GoTrue JWT / OAuth PKCE)"]
    Storage["Supabase Storage\n(Private Buckets via Proxy)"]
    Gemini["Google Gemini API v1beta\n(Bow Wow - Fail-Closed Opt-In)"]
    FCM["Firebase Cloud Messaging v1\n(Opt-In / Aktif di Staging QA)"]

    App -->|"HTTPS REST + SSE (/v1)"| Shelf
    App -.->|"OAuth Browser Redirect (Opt-In)"| Auth
    Shelf -->|"RPC & Query Terotorisasi"| PG
    Shelf -->|"Validasi Token & Sesi"| Auth
    Shelf -->|"Proxy Media Privat"| Storage
    Shelf -.->|"generateContent & countTokens\n(6 Activation Gates)"| Gemini
    Shelf -.->|"Push Data-Only\n(FCM Worker / OAuth 2.0)"| FCM
    FCM -.->|"Push Android"| App
```

- **Flutter Mobile (`app/`):** Menggunakan Riverpod untuk state management, GoRouter untuk routing berbasis peran, penyimpanan sesi terenkripsi (`flutter_secure_storage`), Deep Link / Android App Links (`app_links`), dan rendering Markdown respons Assistant (`flutter_markdown_plus`).
- **Dart Shelf Backend (`server/backend/`):** Satu proses modular monolith (`bin/server.dart`) yang memisahkan lapisan `presentation`, `application`, `domain`, dan `data` pada 7 modul (`auth`, `catalog`, `owner`, `customer`, `admin`, `ai`, `notifications`).
- **Supabase PostgreSQL (`server/supabase/`):** Menegakkan Row Level Security (RLS), transaksi penguncian deterministik, fungsi RPC atomik, serta isolasi batas baca AI melalui schema `ai_context` dan role read-only `ai_reader`.
- **Supabase Storage:** Menggunakan bucket privat `kantin-avatars` dan `kantin-media` yang diakses secara eksklusif melalui proxy backend Shelf.
- **Google Gemini API:** Dipanggil khusus dari backend dengan endpoint resmi `https://generativelanguage.googleapis.com/v1beta`, `followRedirects = false`, model allowlist `gemini-3.5-flash-lite`, dan dual token accounting (kuota pengguna vs batas token proyek).
- **Firebase Cloud Messaging:** Backend mengirim pesan data-only melalui FCM HTTP v1 dengan autentikasi OAuth 2.0 service account lintas proyek. Konfigurasi pengirim hanya berada pada backend; registrasi perangkat diikat pada sesi pengguna. SSE dan REST tetap tersedia apabila push tidak tersedia.
- **Railway:** Hosting container Docker backend berbasis AOT binary non-root dengan healthcheck `GET /v1/health` (`server/backend/railway.json`). Runtime hosted `2.0.3` berjalan dalam lingkungan `staging` untuk QA dan demonstrasi.

---

## Technology Stack

Versi di bawah ini dibedakan menurut sumber aktualnya (SDK/toolchain, dependency constraint, resolved lockfile, serta lingkungan CI dan produksi).

| Teknologi | Versi | Fungsi |
| :--- | :--- | :--- |
| Flutter SDK | `3.44.9` (channel `stable`, CI & lokal) | Framework UI lintas layar untuk aplikasi mobile Android |
| Dart SDK | `3.12.2` (constraint `^3.12.2`, Docker `dart:3.12.2`) | Bahasa pemrograman klien Flutter dan backend Shelf |
| Dart Shelf | `^1.4.2` (resolved `1.4.3`) | Server HTTP dan pipeline middleware backend |
| PostgreSQL (Produksi) | `17.12` (Supabase production; `major_version: 17` pada `config.jsonc`) | Database relasional produksi, RLS, dan fungsi RPC |
| PostgreSQL (CI Testing) | `postgres:16` (`.github/workflows/ci.yml`) | Service container disposable untuk uji migrasi dan regresi SQL di CI |
| Supabase CLI | `3.5.0` (deployment migrasi) | Pengelolaan dan penerapan migrasi skema Supabase |
| Android Build Toolchain | Java `17`, Gradle `9.1.0`, AGP `9.0.1`, Kotlin `2.3.20`, Android SDK `36`, NDK `28.2.13676358` | Kompilasi Android, konfigurasi App Links, dan release signing |
| Container Runtime Backend | Builder `dart:3.12.2`, Runtime `debian:13.6-slim` (`Dockerfile`) | Kompilasi AOT binary backend dan eksekusi non-root (`UID 10001`) |
| Firebase Android BoM | `35.2.0` (Google Services Gradle plugin `4.4.4`, opt-in) | SDK push Android saat build diaktifkan dengan `KC_FCM_ENABLED=true` |
| Google Gemini API | Allowlist `gemini-3.5-flash-lite` (`v1beta`, fail-closed) | Penyedia LLM backend-only untuk fitur Bow Wow |

---

## Direct Dependencies

Daftar berikut memuat seluruh direct dependencies pada `pubspec.yaml` beserta resolved version dari `pubspec.lock`, dengan fungsi yang diverifikasi terhadap pemakaian aktual di source code.

### Flutter (`app/pubspec.yaml` & `app/pubspec.lock`)

| Package | Versi yang digunakan | Fungsi dalam proyek |
| :--- | :--- | :--- |
| `flutter_riverpod` | `^3.5.0` (resolved `3.5.0`) | Manajemen state, dependency injection, dan sinkronisasi lifecycle sesi lintas fitur |
| `go_router` | `^18.1.4` (resolved `18.1.4`) | Routing deklaratif, pemisahan shell per role, dan proteksi navigasi |
| `flutter_secure_storage` | `^11.2.0` (resolved `11.2.0`) | Penyimpanan token sesi autentikasi dan cache lokal terisolasi per akun |
| `app_links` | `^7.2.2` (resolved `7.2.2`) | Penanganan Android App Links (verifikasi email, reset password, ubah email) dan callback OAuth |
| `url_launcher` | `^6.3.2` (resolved `6.3.3`) | Membuka alur browser eksternal untuk Google Sign-In PKCE |
| `crypto` | `^3.0.7` (resolved `3.0.8`) | Pembangkitan PKCE code challenge (SHA-256) dan kunci isolasi cache lokal |
| `file_selector` | `^1.1.0` (resolved `1.1.0`) | Pemilihan file foto profil pengguna, foto kantin, dan foto menu |
| `connectivity_plus` | `^7.3.2` (resolved `7.3.2`) | Pemeriksaan status konektivitas sebelum pengiriman checkout |
| `mobile_scanner` | `7.5.0` (pinned) | Pemindaian kamera barcode Code 128 nomor pesanan oleh Owner |
| `firebase_core` | `5.2.0` (pinned) | Inisialisasi Firebase Android secara kondisional saat `KC_FCM_ENABLED=true` |
| `firebase_messaging` | `17.1.0` (pinned) | Penerimaan pesan data-only dan pengelolaan token perangkat Android (opt-in) |
| `flutter_markdown_plus` | `^1.0.12` (resolved `1.0.12`) | Rendering Markdown non-scrollable khusus pesan Assistant Bow Wow; parser transitive `markdown` resolved `7.3.1` |
| `cupertino_icons` | `^1.0.8` (resolved `1.0.9`) | Aset font ikon bawaan template Flutter (tidak diimpor langsung di `app/lib/`) |
| `flutter_lints` *(dev)* | `^6.0.0` (resolved `6.0.0`) | Aturan analisis statis Flutter (`app/analysis_options.yaml`) |

### Dart Backend (`server/backend/pubspec.yaml` & `server/backend/pubspec.lock`)

| Package | Versi yang digunakan | Fungsi dalam proyek |
| :--- | :--- | :--- |
| `shelf` | `^1.4.2` (resolved `1.4.3`) | HTTP server, request/response pipeline, dan middleware keamanan |
| `shelf_router` | `^1.1.2` (resolved `1.1.5`) | Pemetaan endpoint REST per modul di bawah prefix `/v1` |
| `supabase` | `^2.16.5` (resolved `2.16.5`) | Klien Supabase Auth, pemanggilan RPC PostgreSQL, dan akses Storage privat |
| `http` | `^1.2.2` (resolved `1.6.0`) | Transport HTTP untuk integrasi Supabase, Gemini API, dan FCM/OAuth2 |
| `image` | `^4.13.1` (resolved `4.13.1`) | Validasi dan inspeksi keamanan berkas gambar unggahan (avatar/media) |
| `lints` *(dev)* | `^6.0.0` (resolved `6.1.0`) | Aturan analisis statis Dart (`server/backend/analysis_options.yaml`) |
| `test` *(dev)* | `^1.25.6` (resolved `1.33.0`) | Framework unit test, API test, security test, dan architecture boundary test |

---

## Struktur Repository

```text
kantin_cerdas/
├── .github/workflows/       # Pipeline CI (ci.yml) dan workflow distribusi APK QA tim
├── app/                     # Aplikasi mobile Flutter Android
│   ├── android/             # Konfigurasi Gradle, AndroidManifest, App Links, dan signing guard
│   ├── assets/              # Font PlusJakartaSans dan aset logo aplikasi
│   ├── lib/
│   │   ├── app/             # Bootstrap aplikasi, lifecycle sesi, dan root coordinator
│   │   ├── core/            # Konfigurasi build-time, HTTP client, router, dan secure storage
│   │   ├── features/        # Modul fitur: auth, customer, owner, admin, ai, notifications
│   │   ├── shared/          # Komponen UI dan utilitas bersama lintas modul
│   │   └── theme/           # Token warna, tipografi, radius, spacing, dan tema light/dark
│   └── test/                # Unit test, controller test, dan widget test Flutter
├── server/
│   ├── backend/             # REST API Dart Shelf (modular monolith)
│   │   ├── bin/             # Entrypoint kanonis (bin/server.dart)
│   │   ├── lib/src/         # Layer app, core, infrastructure, dan 7 modul bisnis
│   │   ├── simulation/      # Dataset & skrip simulasi presentasi khusus lingkungan staging
│   │   ├── test/            # Unit test, API test, security test, dan boundary test
│   │   ├── Dockerfile       # Multi-stage AOT build non-root
│   │   └── railway.json     # Konfigurasi deployment dan healthcheck Railway
│   └── supabase/            # Konfigurasi Supabase, 14 migrasi SQL, dan suite pengujian SQL
└── docs/                    # Spesifikasi bisnis, arsitektur, konfigurasi, UI, dan runbook QA
```

Peta navigasi dokumentasi lengkap tersedia pada [docs/INDEX.md](docs/INDEX.md).

---

## Prasyarat Pengembangan

- **Flutter SDK `3.44.9`** dan **Dart SDK `3.12.2`**
- **Java `17`** (Temurin / OpenJDK 17) dan **Android SDK `36`** (untuk build/run Android)
- **Docker** (untuk build image backend dan pengujian PostgreSQL disposable)
- **Proyek Supabase terisolasi** (lokal atau development cloud) dengan konfigurasi Auth & Storage

---

## Konfigurasi Environment

Jangan pernah memasukkan secret asli (`SUPABASE_SECRET_KEY`, `GEMINI_API_KEY`, `FCM_PRIVATE_KEY`, password SMTP, atau kredensial keystore) ke Git, dokumen, Docker image, maupun aplikasi Flutter.

### Frontend Flutter (`app/.env.example`)

Konfigurasi publik dikirim saat kompilasi menggunakan `--dart-define`:

| Variabel `--dart-define` | Default | Fungsi |
| :--- | :--- | :--- |
| `API_BASE_URL` | `http://10.0.2.2:8080` | Base URL backend Dart Shelf (wajib HTTPS publik untuk APK distribusi) |
| `AUTH_EMAIL_LINK_HOST` | *(kosong)* | Hostname HTTPS Android App Links tanpa skema/path |
| `SUPABASE_URL` | *(kosong)* | URL publik proyek Supabase (diperlukan saat Google OAuth aktif) |
| `AUTH_GOOGLE_ENABLED` | `false` | Mengaktifkan tombol Google Sign-In PKCE di klien |
| `KC_LOCAL_QA` | `false` | Profil build release QA lokal (`id.kantincerdas.app.localqa`) |
| `KC_FCM_ENABLED` | `false` | Mengaktifkan plugin Google Services & inisialisasi FCM Android |

Signing release distribusi membaca variabel lingkungan proses Gradle (`KC_RELEASE_STORE_FILE`, `KC_RELEASE_STORE_PASSWORD`, `KC_RELEASE_KEY_ALIAS`, `KC_RELEASE_KEY_PASSWORD`) dan tidak dimasukkan ke `--dart-define`.

Untuk distribusi QA dengan FCM, workflow membaca `KC_FCM_ENABLED` dari GitHub Environment `apk-production` dan `KC_FIREBASE_GOOGLE_SERVICES_JSON` dari Environment Secrets. Konfigurasi Firebase ditulis sementara ke `app/android/app/src/release/google-services.json` saat build. File konfigurasi dan kredensial signing tidak dimasukkan ke repository.

### Backend Dart Shelf (`server/backend/.env.example`)

Salin template ke `server/backend/.env` untuk pengembangan lokal (file `.env` diabaikan Git). Nilai dari `Platform.environment` (shell/Railway) selalu mengungguli `.env`.

Variabel minimum untuk menjalankan backend lokal:

```env
APP_ENV=development
APP_DEBUG=true
SERVER_HOST=127.0.0.1
SERVER_PORT=8080
SUPABASE_URL=https://<your-dev-project-ref>.supabase.co
SUPABASE_PUBLISHABLE_KEY=sb_publishable_<example>
SUPABASE_SECRET_KEY=sb_secret_<example>
AUTH_JWT_AUDIENCE=authenticated
AUTH_JWT_ALLOWED_ALGORITHMS=ES256
AI_PROVIDER_ENABLED=false
FCM_ENABLED=false
```

Matriks lengkap seluruh 92 variabel konfigurasi backend (Grup A–K, termasuk parameter token & gerbang aktivasi Bow Wow) tersedia pada [docs/development/BACKEND_CONFIGURATION.md](docs/development/BACKEND_CONFIGURATION.md). Panduan aktivasi Bow Wow/Gemini tersedia pada [docs/development/ai/AI_FUTURE_ACTIVATION.md](docs/development/ai/AI_FUTURE_ACTIVATION.md).

---

## Menjalankan Aplikasi (Quick Start)

### 1. Menjalankan Backend Lokal

```bash
cd server/backend
test -e .env || cp .env.example .env
dart pub get --enforce-lockfile
dart run bin/server.dart
```

Verifikasi proses server:

```bash
curl --fail --show-error http://127.0.0.1:8080/v1/health
```

### 2. Menjalankan Aplikasi Flutter (Android)

```bash
cd app
flutter pub get --enforce-lockfile
flutter run \
  --dart-define=API_BASE_URL=http://10.0.2.2:8080 \
  --dart-define=AUTH_GOOGLE_ENABLED=false
```

Untuk perangkat Android fisik via USB, arahkan port loopback dengan `adb reverse tcp:8080 tcp:8080`, lalu gunakan `API_BASE_URL=http://127.0.0.1:8080`.

---

## Database Migration

Seluruh 14 migrasi SQL bersifat **forward-only** dan tersimpan berurutan di `server/supabase/migrations/` (`20261118000001_auth_initial.sql` hingga `20261207000002_bow_wow_conversation_management.sql`).

- **Development:** Terapkan seluruh 14 migrasi berurutan pada instance Supabase lokal atau proyek Supabase development terisolasi, lalu verifikasi struktur menggunakan `server/supabase/verify_initial_schema.sql`.
- **Testing (Disposable):** Gunakan container PostgreSQL sementara (`postgres:16` atau `postgres:17`), terapkan `server/supabase/tests/fixtures/provider_schema.sql` terlebih dahulu (khusus database disposable, **jangan pernah diterapkan ke Supabase hosted**), lalu jalankan 14 migrasi dan suite uji pada `server/supabase/tests/`.
- **Production:** Penerapan dilakukan secara manual dan terkontrol oleh pemilik proyek (tidak ada auto-migration di CI/CD). Seluruh 14 migrasi — termasuk patch kompatibilitas ownership transfer PostgreSQL 17 pada `20261207000001_bow_wow_ai_architecture.sql` — telah diterapkan dan diverifikasi pada Supabase production PostgreSQL `17.12` menggunakan Supabase CLI `3.5.0`.

---

## Testing

### Flutter Analyze & Tests

```bash
cd app
flutter pub get --enforce-lockfile
flutter analyze --no-pub --fatal-infos --fatal-warnings lib test
flutter test --no-pub
```

Targeted widget test untuk Markdown Bow Wow:

```bash
cd app
flutter test --no-pub test/features/ai/bow_wow_markdown_rendering_test.dart
```

### Status Verifikasi QA

| Pengujian | Hasil terakhir yang dilaporkan |
| :--- | :--- |
| Flutter analyze (hotfix) | PASS |
| Markdown widget tests (hotfix) | 9/9 PASS |
| AI feature tests (hotfix) | 37/37 PASS |
| Full Flutter regression (hotfix) | 257/257 PASS |
| Backend regression (baseline `2.0.3`) | 406/406 PASS |
| Migrasi database hosted | 14/14 diterapkan |
| GitHub CI/CD (`2.0.3+7`) | PASS; APK dipublikasikan |
| GitHub CI (commit hotfix `2df4d2b`) | Berjalan saat peninjauan; belum diklaim PASS |
| Bow Wow hosted inference dan follow-up | Smoke test PASS; provider pernah mengembalikan HTTP 503 karena high demand |
| FCM device registration | HTTP 200 teramati pada perangkat Android |
| FCM push delivery dan isolasi antar akun | Belum diterima end-to-end |
| Markdown hotfix pada Android fisik | PENDING |

Angka pengujian otomatis lokal berasal dari laporan implementasi, bukan hasil rerun independen saat pembaruan README. Hasil smoke test tidak menggantikan full end-to-end acceptance. Gangguan eksternal Gemini HTTP 503 harus dicatat sebagai BLOCKED jika terjadi saat pengujian; fitur transaksi dan Pencarian Kantin tetap dapat diuji secara terpisah.

### Dart Backend Analyze, Architecture Boundary & Tests

```bash
cd server/backend
dart pub get --enforce-lockfile
dart analyze --fatal-infos --fatal-warnings
dart test test/architecture/architecture_boundary_test.dart
dart test
```

Suite pengujian keamanan backend yang dijalankan bersama `dart test` mencakup `test/modules/ai/bow_wow_security_test.dart`, `test/transport_security_test.dart`, dan `test/auth_api_test.dart`.

### PostgreSQL Integration & RLS Tests (Disposable Container)

Pengujian SQL pada CI (`.github/workflows/ci.yml`) berjalan pada container `postgres:16` dengan urutan:
1. `server/supabase/tests/fixtures/provider_schema.sql`
2. Seluruh 14 file `server/supabase/migrations/*.sql` secara berurutan
3. 11 suite SQL: `auth.sql`, `owner.sql`, `catalog_compat.sql`, `customer.sql`, `admin.sql`, `ai.sql`, `ai_catalog_select_v2.sql`, `bow_wow.sql`, `bow_wow_conversation_management.sql`, `realtime_push.sql`, `fcm_session_bindings.sql` (serta `qa_pgtap.sql` bila ekstensi `pgTAP` tersedia).

Untuk memverifikasi kompatibilitas role non-superuser PostgreSQL 17, jalankan pengujian terpisah pada container disposable `postgres:17` yang menerapkan 12 migrasi awal dan 2 migrasi Bow Wow menggunakan role migrasi non-superuser.

### GitHub Actions CI

Workflow [.github/workflows/ci.yml](.github/workflows/ci.yml) menjalankan 6 job wajib (`hygiene`, `backend`, `sql-migrations`, `flutter`, `android-debug-apk`, `docker-backend`) yang dikunci oleh `ci-gate` (`CI Required Gate`).

---

## Build dan Deployment

Panduan teknis dan checklist lengkap tersedia pada [docs/development/infra/DOCKER_CICD_PREPARATION_v2.0.0.md](docs/development/infra/DOCKER_CICD_PREPARATION_v2.0.0.md) dan [docs/AUTH.md](docs/AUTH.md).

### Build Android APK

- **Debug APK (pengujian lokal / CI):**
  ```bash
  cd app
  flutter build apk --debug --no-pub
  ```
- **Release APK (distribusi bertanda tangan):** Mensyaratkan HTTPS `API_BASE_URL` ber-hostname publik, `AUTH_EMAIL_LINK_HOST` terverifikasi (Digital Asset Links), dan 4 variabel lingkungan keystore produksi (`KC_RELEASE_*`). Validasi dilakukan otomatis oleh task Gradle `validateReleaseConfiguration`.

### Backend Docker & Railway

```bash
docker build -f server/backend/Dockerfile -t kantin-cerdas-backend:local server/backend
```

- Deployment Railway menggunakan `Root Directory = /server/backend` dan `Railway Config File Path = /server/backend/railway.json` dengan healthcheck `GET /v1/health`.
- Jangan menyetel `SERVER_PORT` tetap di Railway Variables; `docker-entrypoint.sh` otomatis memetakan `PORT` dinamis dari Railway dan menetapkan `SERVER_HOST=0.0.0.0`.
- Pastikan `SECURITY_ALLOWED_HOSTS` menyertakan `<domain-railway>,healthcheck.railway.app`.

### GitHub Actions CD — Signed Android APK

Workflow [.github/workflows/apk-distribution-production.yml](.github/workflows/apk-distribution-production.yml) mendistribusikan APK QA tim secara manual (`workflow_dispatch`). Workflow menggunakan GitHub Environment `apk-production` untuk signing dan konfigurasi Firebase.

1. Pastikan versi aplikasi dan build number pada `app/pubspec.yaml` sudah sesuai dengan rilis berikutnya, serta tag target belum digunakan.
2. Pastikan commit `main` yang akan didistribusikan telah melewati `CI Required Gate` pada workflow CI untuk commit yang sama.
3. Buka [APK Distribution](https://github.com/Doni-15/kantin-cerdas/actions/workflows/apk-distribution-production.yml), pilih branch `main`, lalu jalankan workflow. Biarkan `build_number` kosong untuk mengikuti versi pada `pubspec.yaml`.
4. Workflow memvalidasi konfigurasi, membangun dan memverifikasi signed APK (application ID, version code, sertifikat, manifest, dan resource Firebase jika FCM aktif), lalu membuat checksum SHA-256.
5. Workflow menerbitkan tag `qa-v<version>-build-<number>` dan GitHub pre-release berisi APK serta `SHA256SUMS.txt`.
6. Uji instalasi/update dan fitur pada perangkat fisik sebelum menyatakan final acceptance. Jangan menimpa tag atau APK rilis sebelumnya.

Rilis `qa-v2.0.3-build-7` telah berhasil didistribusikan dengan FCM aktif. Target hotfix selanjutnya adalah `qa-v2.0.4-build-8` setelah penyelarasan versi dan CI sukses. Hotfix Markdown hanya membutuhkan distribusi ulang aplikasi Flutter; tidak membutuhkan perubahan backend atau migrasi database. Publikasi distribusi produksi akhir tetap memerlukan verifikasi perangkat fisik, layanan eksternal, dan penyelesaian temuan kritis.