<div align="center">
  <img src="app/assets/images/logos/app_logo.png" alt="Logo Kantin Cerdas" width="110" />
  <h1>Kantin Cerdas</h1>
  <p><strong>Sistem pemesanan makanan kantin kampus berbasis aplikasi mobile.</strong></p>
  <p>Pesan makanan, pantau status pesanan, lalu ambil dan bayar tunai di stan.</p>
  <p>
    <a href="https://github.com/Doni-15/kantin-cerdas/actions/workflows/ci.yml"><img src="https://github.com/Doni-15/kantin-cerdas/actions/workflows/ci.yml/badge.svg?branch=main" alt="Continuous Integration" /></a>
    <img src="https://img.shields.io/badge/Release-v2.0.0-2563EB" alt="Release v2.0.0" />
    <img src="https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white" alt="Android" />
  </p>
  <p><a href="#fitur">Fitur</a> · <a href="#arsitektur">Arsitektur</a> · <a href="#menjalankan-proyek">Instalasi</a> · <a href="#pengujian">Pengujian</a> · <a href="#dokumentasi">Dokumentasi</a></p>
</div>

## Tentang Proyek

**Kantin Cerdas** adalah aplikasi mobile yang dirancang untuk mendigitalisasi proses pemesanan makanan di lingkungan kampus. Aplikasi menghubungkan pelanggan, pemilik stan, dan administrator dalam satu sistem, mulai dari penelusuran katalog hingga penyelesaian pesanan.

Pelanggan dapat memesan makanan tanpa harus menunggu proses pencatatan pesanan secara manual. Pemilik stan memperoleh sarana untuk mengelola menu, stok, dan antrean pesanan, sementara administrator mengelola akses pengguna serta pengajuan kepemilikan stan.

Model transaksi menggunakan pembayaran tunai saat pengambilan (*cash on pickup*), bukan pembayaran digital di dalam aplikasi.

## Fitur

| Pelanggan (`customer`) | Pemilik stan (`owner`) | Administrator (`admin`) |
| --- | --- | --- |
| Katalog dan pencarian menu | Pengelolaan profil stan | Dashboard administrasi |
| Keranjang dan checkout | Pengelolaan kategori, menu, harga, dan stok | Peninjauan pengajuan pemilik stan |
| Pelacakan status dan riwayat pesanan | Pengelolaan antrean dan status pesanan | Pengelolaan akses pengguna |
| Barcode pengambilan pesanan | Pemindaian barcode dan pencarian kode pesanan | Pemantauan data kantin |
| Pengajuan menjadi pemilik stan | Pengelolaan foto dan informasi stan | Pengelolaan status akun |
| AI Food Assistant | Pengaturan akun | Pengaturan akun |

Fitur pendukung meliputi autentikasi, verifikasi email, pemulihan kata sandi, pengelolaan sesi, notifikasi realtime, serta integrasi Firebase Cloud Messaging (FCM). Google Sign-In, AI Food Assistant, dan push notification bergantung pada konfigurasi layanan dan feature flag yang sesuai.

### Alur pemesanan

```mermaid
flowchart LR
    A[Telusuri menu] --> B[Keranjang]
    B --> C[Checkout]
    C --> D[Pemilik memproses pesanan]
    D --> E[Pesanan siap diambil]
    E --> F[Pengambilan dan pembayaran tunai]
```

Satu pesanan ditujukan kepada satu stan. Alur di atas merupakan ringkasan skenario normal, bukan diagram seluruh transisi status pesanan.

## Desain Antarmuka (UI/UX)

Desain antarmuka Kantin Cerdas mencakup tata letak, komponen
visual, navigasi, dan alur interaksi pengguna untuk Customer,
Owner, dan Admin.

Dokumentasi desain dapat diakses melalui tautan berikut:

[Mockup Kantin Cerdas — Figma](https://www.figma.com/design/0b2Hc531lgqN36I5iDiQL9/Mockup-Kantin-Cerdas)

---

## Arsitektur

Kantin Cerdas menggunakan arsitektur tiga lapis (*three-tier architecture*): aplikasi Flutter, REST API berbasis Dart Shelf, dan layanan Supabase. Logika bisnis dan kontrol akses dijalankan melalui backend; konfigurasi berhak akses tinggi tidak disimpan pada klien.

```mermaid
flowchart TD
    subgraph Client["Mobile Client — Flutter"]
        UI[Presentation] --> State[Application / Riverpod]
        State --> Data[Data / Repository]
        Data --> HTTP[HTTP Client]
    end
    HTTP -->|HTTPS / REST API| API[Dart Shelf Backend]
    API --> DB[(PostgreSQL)]
    API --> Auth[Supabase Auth]
    API --> Storage[Supabase Storage]
    API -.->|Opsional| AI[AI Provider]
    API -.->|Opsional| FCM[Firebase Cloud Messaging]
    FCM -.-> Client
```

Backend menyediakan modul `auth`, `catalog`, `customer`, `owner`, `admin`, `ai`, dan `notifications` melalui API `/v1`. Pembagian fitur pada klien memisahkan tanggung jawab antarmuka, pengelolaan state, akses data, serta komponen inti aplikasi.

## Tech Stack

| Lapisan | Teknologi |
| --- | --- |
| Mobile | Flutter 3.44.9 · Dart 3.12.2 · Android |
| State management | Riverpod |
| Routing | GoRouter |
| Backend | Dart Shelf · Shelf Router · REST API |
| Database | PostgreSQL 16 (target pengujian CI) · Supabase |
| Authentication & storage | Supabase Auth · Supabase Storage · Flutter Secure Storage |
| Notifikasi | Realtime/SSE · Firebase Cloud Messaging |
| Pemindaian | Mobile Scanner |
| Infrastruktur | Docker · Railway |
| Quality assurance | GitHub Actions · Flutter Test · Dart Test · PostgreSQL SQL tests |

Versi SDK di atas mengikuti konfigurasi CI. Versi dependensi terpasang mengikuti masing-masing `pubspec.lock`.

## Struktur Repository

```text
kantin-cerdas/
├── .github/workflows/       # Otomasi CI dan distribusi APK
├── app/                     # Aplikasi Flutter
│   ├── android/             # Konfigurasi Android dan signing
│   ├── assets/              # Logo, gambar, dan font
│   ├── lib/
│   │   ├── app/             # Bootstrap, composition root, lifecycle
│   │   ├── core/            # Konfigurasi, jaringan, sesi, dan storage
│   │   ├── features/        # Auth, customer, owner, admin, AI, notifications
│   │   └── shared/          # Komponen lintas fitur
│   └── test/                # Unit, widget, dan regression tests
├── server/
│   ├── backend/             # REST API, konfigurasi, dan pengujian backend
│   └── supabase/            # Migrasi PostgreSQL dan pengujian SQL
└── docs/                    # Spesifikasi bisnis, arsitektur, UI, dan pengembangan
```

## Menjalankan Proyek

### Prasyarat

- Git, Flutter SDK 3.44.9, dan Dart SDK 3.12.2 (baseline CI).
- JDK 17, Android SDK, serta emulator atau perangkat Android.
- Proyek Supabase development/staging yang telah dikonfigurasi dan memiliki skema yang sesuai dengan migrasi repository.
- Docker (opsional untuk menjalankan backend dalam container).

### 1. Clone repository

```bash
git clone https://github.com/Doni-15/kantin-cerdas.git
cd kantin-cerdas
```

### 2. Jalankan backend

Dari root repository, pada terminal pertama:

```bash
cd server/backend
dart pub get --enforce-lockfile
cp -n .env.example .env
chmod 600 .env
```

Isi konfigurasi Supabase dan pengaturan layanan pada `.env` menggunakan kredensial development/staging yang sah. Ikuti [panduan konfigurasi backend](docs/development/BACKEND_CONFIGURATION.md) dan pastikan migrasi database telah diterapkan pada lingkungan yang dituju.

```bash
dart run bin/server.dart
```

Periksa endpoint kesehatan dari terminal lain (port lokal default `8080`):

```bash
curl http://127.0.0.1:8080/v1/health
```

Respons health yang berhasil mengonfirmasi server berjalan, bukan keberhasilan seluruh integrasi database atau layanan eksternal.

### 3. Jalankan aplikasi Flutter

Dari root repository, pada terminal kedua, dengan emulator Android aktif:

```bash
cd app
flutter doctor -v
flutter pub get --enforce-lockfile
flutter devices
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080
```

Untuk perangkat fisik melalui USB, gunakan `adb reverse tcp:8080 tcp:8080` dan `API_BASE_URL=http://127.0.0.1:8080`. Untuk backend hosted, gunakan URL HTTPS yang sesuai.

### Konfigurasi klien

| Variabel build-time | Keterangan |
| --- | --- |
| `API_BASE_URL` | URL backend; default emulator `http://10.0.2.2:8080`. |
| `SUPABASE_URL` | URL publik proyek Supabase, diperlukan untuk integrasi Google Sign-In. |
| `AUTH_GOOGLE_ENABLED` | Mengaktifkan Google Sign-In; default `false`. |
| `AUTH_EMAIL_LINK_HOST` | Hostname Android App Links, tanpa skema atau path. |
| `KC_FCM_ENABLED` | Mengaktifkan integrasi Firebase pada build Android; default `false`. |
| `KC_LOCAL_QA` | Profil release-mode QA lokal; bukan untuk distribusi. |

Lihat [`app/.env.example`](app/.env.example) dan [`server/backend/.env.example`](server/backend/.env.example) untuk kontrak konfigurasi lengkap. Template Flutter merupakan referensi `--dart-define`, bukan file yang dimuat otomatis saat runtime.

## Pengujian

Jalankan perintah berikut dari direktori yang sesuai.

**Flutter — `app/`**

```bash
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub --fatal-infos --fatal-warnings lib test
flutter test --no-pub
flutter build apk --debug --no-pub
```

**Backend — `server/backend/`**

```bash
dart pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed bin lib test
dart analyze --fatal-infos --fatal-warnings
dart test
```

Pengujian database tersedia di [`server/supabase/tests/`](server/supabase/tests/). Gunakan database disposable atau development yang terisolasi, bukan database production.

Workflow [CI](.github/workflows/ci.yml) dikonfigurasi untuk pemeriksaan repository dan secret, analisis serta pengujian Dart/Flutter, migrasi dan pengujian PostgreSQL, build APK debug, dan smoke test Docker. Status aktual dapat dilihat di [GitHub Actions](https://github.com/Doni-15/kantin-cerdas/actions).

## Deployment dan Distribusi

Backend mendukung deployment Docker pada Railway melalui [`Dockerfile`](server/backend/Dockerfile) dan [`railway.json`](server/backend/railway.json). Konfigurasi staging/production harus dipasang melalui environment variables pada platform hosting, termasuk pengaturan host yang diizinkan dan kredensial Supabase.

Distribusi APK Android menggunakan konfigurasi HTTPS, Android App Links, dan signing key distribusi yang sah. Workflow [`apk-distribution-production.yml`](.github/workflows/apk-distribution-production.yml) menyediakan otomasi distribusi sesuai konfigurasi repository.

Jangan menggunakan APK debug atau profil `KC_LOCAL_QA` sebagai artefak distribusi production. Kesiapan production tetap bergantung pada hasil CI, konfigurasi hosted, dan pengujian penerimaan pada perangkat.

## Keamanan

- Simpan `SUPABASE_SECRET_KEY`, kredensial AI/FCM, password, token privat, dan signing key hanya pada lingkungan yang berwenang.
- Jangan commit `.env` berisi konfigurasi asli, `google-services.json`, file keystore, atau file konfigurasi lokal sensitif.
- Seluruh nilai yang dimasukkan melalui `--dart-define` dapat terekspos di APK; gunakan hanya konfigurasi publik.
- Gunakan HTTPS untuk distribusi, validasi otorisasi di backend, dan terapkan migrasi serta kebijakan akses database yang sesuai.

Jika kredensial terekspos, segera rotasi atau cabut kredensial tersebut dan bersihkan riwayat Git yang terdampak. Jangan mengirim nilai kredensial melalui issue atau pull request.

## Dokumentasi

| Dokumen | Isi |
| --- | --- |
| [Arsitektur MVP Android](docs/architecture/07_Arsitektur_MVP_Android.md) | Arsitektur dan batas komponen sistem. |
| [Spesifikasi bisnis](docs/business/) | Aturan pesanan, customer, owner, autentikasi, admin, dan AI. |
| [Spesifikasi UI](docs/ui/) | Rancangan antarmuka dan alur layar. |
| [Konfigurasi backend](docs/development/BACKEND_CONFIGURATION.md) | Environment variables dan integrasi layanan. |
| [Inisialisasi Android](docs/development/10_Inisialisasi_Proyek_Android.md) | Persiapan proyek dan konfigurasi Android. |
| [Pengujian dan kriteria penerimaan](docs/development/08_Pengujian_dan_Kriteria_Penerimaan.md) | Referensi QA dan acceptance criteria. |

## Pengembangan dan Kontribusi

Branch `main` merupakan jalur integrasi utama, sedangkan [`KantinCerdasv2.0.0`](https://github.com/Doni-15/kantin-cerdas/tree/KantinCerdasv2.0.0) merupakan branch referensi versi 2.0.0. Versi paket Flutter pada `pubspec.yaml` masih `1.0.0+1`; penamaan branch release tidak otomatis mengubah versi APK.

Gunakan branch terpisah untuk setiap perubahan, pertahankan batas tanggung jawab modul, tambahkan pengujian yang relevan, dan ajukan Pull Request setelah pemeriksaan lokal selesai. Hindari perubahan langsung pada `main` serta penulisan ulang riwayat bersama.

Kantin Cerdas dikembangkan sebagai proyek kolaboratif mahasiswa. Riwayat kontribusi dapat dilihat pada [halaman Contributors](https://github.com/Doni-15/kantin-cerdas/graphs/contributors) dan branch pengembangan yang tersedia.

---

<div align="center">
  <strong>Kantin Cerdas</strong><br />
  Digitalisasi pemesanan makanan di lingkungan kampus.
</div>
