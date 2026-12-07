# Panduan Aktivasi Bow Wow (Google Gemini API)

Dokumen ini menjelaskan syarat aktivasi, konfigurasi backend, pengujian, dan prosedur rollback untuk layanan asisten AI **Bow Wow** pada Kantin Cerdas (`2.0.3+7`).

---

## 1. Status Arsitektur Saat Ini

- **Status default runtime:** **NONAKTIF / FAIL-CLOSED** (`AI_PROVIDER_ENABLED=false`).
- **Arsitektur aktif:** LLM-first berbasis Google Gemini REST API `v1beta` dengan native function calling dan 6 generic retrieval tools read-only (`ai_context.*` melalui role `ai_reader`).
- **Tanpa legacy conversational fallback:** Apabila Bow Wow dinonaktifkan, mengalami gangguan upstream, atau kuota harian pengguna/proyek habis, pengguna diarahkan langsung ke fitur **Pencarian Kantin** utama (`/customer/search`). Alur katalog, keranjang, dan checkout tetap beroperasi independen.
- **Kuota pengguna:** 4.000 *user-visible tokens* (pesan input pengguna + balasan akhir asisten) per Customer per hari berdasarkan tanggal `Asia/Jakarta` (reset pukul 00.00 WIB, tanpa rollover).
- **Dual token accounting:** Kuota pengguna (user-visible tokens) dicatat terpisah dari batas keamanan token provider harian tingkat proyek (`AI_PROJECT_DAILY_TOKEN_CAP`).

---

## 2. Enam Gerbang Aktivasi Wajib (`AiProviderConfig.validateActivation()`)

Kode validasi berada pada [ai_provider_config.dart](../../../server/backend/lib/src/modules/ai/domain/ai_provider_config.dart). Seluruh 6 gerbang berikut wajib terpenuhi; kegagalan salah satu gerbang memicu fail-closed aman:

1. **`AI_PROVIDER_ENABLED=true`** — Kill switch utama backend.
2. **`AI_FREE_TIER_VERIFIED=true`** — Verifikasi kepatuhan Free Tier Rp0 tanpa Cloud Billing tak terotorisasi.
3. **`AI_PRIVACY_AUDIENCE_VERIFIED=true`** — Verifikasi kelayakan audiens kampus, kebijakan privasi Google AI Studio Free Tier, dan disclosure UI (`PRIV-DEC-03`).
4. **`GEMINI_MODEL`** — Wajib termasuk explicit verified allowlist (`gemini-3.5-flash-lite`; tidak menerima wildcard).
5. **`GEMINI_API_KEY`** — API key server-only dari Google AI Studio (disimpan eksklusif di environment backend/Railway Secrets, **tidak pernah** di Flutter, Git, atau database).
6. **`AI_PROJECT_DAILY_TOKEN_CAP > 0` dan `GEMINI_API_BASE_URL` resmi** — Batas token harian proyek diisi berdasarkan kuota aktual dashboard Google AI Studio, dan endpoint dibatasi ketat ke `https://generativelanguage.googleapis.com/v1beta` (HTTPS tanpa port, `userInfo`, query, maupun fragment; `followRedirects = false`).

> **Catatan Deprecation:** Variabel lama `AI_PROJECT_DAILY_CAP` (basis jumlah pesan) sudah tidak digunakan. Menyetel `AI_PROJECT_DAILY_CAP` tanpa `AI_PROJECT_DAILY_TOKEN_CAP` memicu fail-closed dan tidak melakukan konversi otomatis dari pesan ke token.

---

## 3. Prasyarat Database & Keamanan

- Seluruh 14 migrasi pada `server/supabase/migrations/` — termasuk `20261207000001_bow_wow_ai_architecture.sql` (dengan patch kompatibilitas PostgreSQL 17) dan `20261207000002_bow_wow_conversation_management.sql` — harus sudah diterapkan.
- Role database `ai_reader` hanya memiliki izin baca atas 4 view terotorisasi pada schema `ai_context` dan memiliki 4 retrieval RPC `SECURITY DEFINER STABLE` tanpa akses ke tabel autentikasi, pesanan, maupun kuota.
- Seluruh 8 tabel Bow Wow wajib mengaktifkan Row Level Security (RLS).

---

## 4. Langkah Evaluasi Terkontrol (Staging / QA)

1. Pastikan seluruh pengujian lokal lulus (`dart analyze`, `dart test`, `flutter analyze`, `flutter test`, dan regresi SQL PostgreSQL 16 & 17).
2. Jalankan backend (`bin/server.dart`) pada lingkungan staging terisolasi dengan ke-6 gerbang aktif dan nilai `AI_PROJECT_DAILY_TOKEN_CAP` uji yang aman.
3. Verifikasi perilaku utama:
   - `GET /v1/ai/status` menampilkan status siap dan kuota harian `4000` token tanpa membocorkan kredensial.
   - Percakapan kuliner umum dan rekomendasi katalog nyata menggunakan 6 retrieval tools read-only; kartu rekomendasi hanya menavigasi ke detail menu tanpa mutasi keranjang/checkout (`AI-005`).
   - Multi-percakapan (buat percakapan baru, buka ulang, lanjutkan, rename, hapus, pencarian riwayat, paginasi) terisolasi konteksnya namun berbagi satu kuota harian per akun.
   - Saat kuota pengguna atau batas proyek habis, status `quota_exhausted` mengarahkan pengguna ke Pencarian Kantin utama tanpa mengurangi integritas transaksi normal.

---

## 5. Prosedur Aktivasi & Rollback Instan

### Aktivasi (Backend Environment / Railway Variables)

```env
AI_PROVIDER_ENABLED=true
AI_FREE_TIER_VERIFIED=true
AI_PRIVACY_AUDIENCE_VERIFIED=true
GEMINI_API_KEY=<isi-dari-google-ai-studio-secrets>
GEMINI_API_BASE_URL=https://generativelanguage.googleapis.com/v1beta
GEMINI_MODEL=gemini-3.5-flash-lite
AI_DAILY_USER_TOKEN_LIMIT=4000
AI_PROJECT_DAILY_TOKEN_CAP=<angka-aktual-dashboard-google-ai-studio>
```

Restart proses backend (`bin/server.dart`) agar konfigurasi berlaku. Tidak diperlukan build ulang aplikasi Flutter.

### Rollback Instan

1. Ubah `AI_PROVIDER_ENABLED=false` pada environment backend / Railway Variables.
2. Restart proses backend (`bin/server.dart`).
3. Bow Wow segera masuk ke mode tidak tersedia secara aman dan pengguna diarahkan ke Pencarian Kantin utama.
