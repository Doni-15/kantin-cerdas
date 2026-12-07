# Panduan Konfigurasi Backend — Kantin Cerdas (Dart Shelf)

Dokumen ini adalah panduan utama pengisian environment variables dan pengaturan layanan eksternal untuk backend `server/backend/`. Kontrak template resmi berada di [server/backend/.env.example](../../server/backend/.env.example).

> **Aturan Keamanan Mutlak (Zero Secrets):**
> Jangan pernah memasukkan secret asli (`SUPABASE_SECRET_KEY`, `GEMINI_API_KEY`, `FCM_PRIVATE_KEY`, password SMTP, atau credential OAuth) ke dokumen ini, Git, Docker image, maupun aplikasi Flutter (`app/`).

---

## 1. Cara Kerja Environment Loading & Precedence

1. **Sumber & Urutan Prioritas:**
   - `EnvConfig.load()` ([env_config.dart](../../server/backend/lib/src/core/config/env_config.dart)) membaca file `.env` relatif terhadap direktori kerja `server/backend/`, lalu menggabungkannya dengan `Platform.environment`.
   - **Precedence:** `Platform.environment` (shell OS / Railway Variables) **selalu menang** atas nilai yang tertulis di `.env`.
   - Pada container Docker/Railway, [docker-entrypoint.sh](../../server/backend/docker-entrypoint.sh) memetakan `PORT` → `SERVER_PORT` (bila `SERVER_PORT` kosong) dan menetapkan fallback `SERVER_HOST=0.0.0.0`.
2. **Aturan Parsing Strict (`EnvConfig` & `env_parsers.dart`):**
   - UTF-8 BOM di baris pertama dihapus otomatis; baris kosong dan komentar `#` dilewati; prefix `export ` didukung.
   - **Fail-fast:** Key tidak valid (`^[A-Za-z_][A-Za-z0-9_]*$`), **key duplikat** dalam `.env`, atau tanda kutip tak berpasangan langsung melempar `FormatException`.
   - Seluruh parser boolean (`readEnvBool`, termasuk `NotificationsConfig`) hanya menerima `true` atau `false` (nilai `1`/`0`/`yes` ditolak).
   - Seluruh parser integer (`readEnvInt`, termasuk `NotificationsConfig`) menolak angka tidak valid atau di luar rentang `[min, max]`.
   - **Variabel list:** `AUTH_JWT_ALLOWED_ALGORITHMS`, `SECURITY_ALLOWED_HOSTS`, `CORS_ALLOWED_ORIGINS`, `CORS_ALLOWED_METHODS`, `CORS_ALLOWED_HEADERS`, dan `STORAGE_ALLOWED_IMAGE_TYPES` menolak nilai kosong (`KEY=`). Pertahankan nilai valid atau hapus barisnya untuk memakai default kode.
3. **Validasi Lintas Konfigurasi & Production Safety Guards (`app_config.dart`):**
   - `SUPABASE_PROJECT_REF`, `AUTH_JWKS_URL`, `AUTH_JWT_ISSUER`, dan `STORAGE_PUBLIC_BASE_URL` **diturunkan otomatis** dari `SUPABASE_URL` ketika dikosongkan.
   - `_validateSupabaseIntegration()` memastikan origin `AUTH_JWKS_URL`, `AUTH_JWT_ISSUER`, dan `STORAGE_PUBLIC_BASE_URL` identik dengan origin `SUPABASE_URL`.
   - `_validateProductionSafety()` pada `APP_ENV=production` **wajib menolak** (`FormatException`):
     - `APP_DEBUG=true`
     - `LOG_INCLUDE_STACK_TRACE=true`
     - `AUTH_REQUIRE_EMAIL_VERIFIED=false`
   - Pada `APP_ENV=production`, Google OAuth tetap nonaktif meskipun `AUTH_GOOGLE_ENABLED=true` kecuali `AUTH_GOOGLE_PRODUCTION_VERIFIED=true`.
4. **Perilaku Startup:** Backend tidak membuka koneksi jaringan eager ke Supabase/DB saat `serve()`. Endpoint `GET /v1/health` langsung merespons setelah konfigurasi lolos validasi dan server berhasil bind port.

---

## 2. Matriks Lengkap Environment Variables (92 Variabel Dart + 1 Variabel Container)

| Grup | Variabel | Tipe | Status | Default Kode | Secret | Catatan Utama |
| :--- | :--- | :---: | :---: | :--- | :---: | :--- |
| **A. App** | `APP_NAME` | `String` | Opsional | `Kantin Cerdas API` | Tidak | Ditampilkan di `/v1/health` & log startup |
| A | `APP_ENV` | `Enum` | Opsional | `development` | Tidak | `development` (`dev`), `staging`, `production` (`prod`) |
| A | `APP_DEBUG` | `Bool` | Opsional | `true` (dev) / `false` (lainnya) | Tidak | **Prod guard:** wajib `false` di `production` |
| A | `APP_TIMEZONE` | `String` | Opsional | `Asia/Jakarta` | Tidak | Metadata WIB (perhitungan bisnis aktif di PostgreSQL) |
| A | `APP_LOCALE` | `String` | Opsional | `id_ID` | Tidak | Regex `^[a-z]{2}_[A-Z]{2}$` |
| A | `APP_VERSION` | `String` | Opsional | `2.0.2` | Tidak | SemVer `^\d+\.\d+\.\d+$` (sesuai versi paket backend) |
| **B. Server** | `PORT` *(shell)* | `Int` | Cond. | *(Railway)* | Tidak | Dipetakan `docker-entrypoint.sh` → `SERVER_PORT` |
| B | `SERVER_HOST` | `String` | Opsional | `0.0.0.0` | Tidak | Dev lokal: `127.0.0.1`; Docker/Railway: `0.0.0.0` |
| B | `SERVER_PORT` | `Int` | Opsional | `8080` (`0..65535`) | Tidak | Jangan set tetap di Railway Variables |
| B | `API_PREFIX` | `String` | Opsional | `/v1` | Tidak | Cocokkan dengan `/v1/health` di `railway.json` |
| B | `SERVER_REQUEST_TIMEOUT_SECONDS` | `Int` | Opsional | `30` (`1..3600`) | Tidak | Timeout request middleware |
| B | `SERVER_SHUTDOWN_TIMEOUT_SECONDS` | `Int` | Opsional | `30` (`1..3600`) | Tidak | Batas graceful shutdown SIGINT/SIGTERM |
| B | `SERVER_MAX_REQUEST_BODY_BYTES` | `Int` | Opsional | `10485760` (`1..10485760`) | Tidak | Maks 10 MiB |
| B | `SERVER_MAX_CONCURRENT_BODY_REQUESTS` | `Int` | Opsional | `10` (`1..100`) | Tidak | Batas body request paralel |
| **C. Supabase** | `SUPABASE_URL` | `HTTPS Uri` | **Wajib** | *(tidak ada)* | Tidak | Cloud: `https://<20-char>.supabase.co`; loopback hanya dev |
| C | `SUPABASE_PROJECT_REF` | `String` | Opsional | Auto dari `SUPABASE_URL` | Tidak | Kosongkan agar otomatis |
| C | `SUPABASE_PUBLISHABLE_KEY` | `String` | **Wajib** | *(tidak ada)* | Tidak | Cloud wajib awalan `sb_publishable_` |
| C | `SUPABASE_SECRET_KEY` | `String` | **Wajib** | *(tidak ada)* | **YA** | Cloud wajib awalan `sb_secret_` |
| C | `SUPABASE_REQUEST_TIMEOUT_SECONDS` | `Int` | Opsional | `15` (`1..300`) | Tidak | Timeout ke Supabase Auth/Storage |
| C | `SUPABASE_MAX_RETRIES` | `Int` | Opsional | `2` (`0..10`) | Tidak | Retry klien Supabase & Storage |
| **D. Auth** | `AUTH_JWKS_URL` | `HTTPS Uri` | Opsional | Auto `<URL>/auth/v1/.well-known/jwks.json` | Tidak | Origin wajib sama dengan `SUPABASE_URL` |
| D | `AUTH_JWT_ISSUER` | `HTTPS Uri` | Opsional | Auto `<URL>/auth/v1` | Tidak | Dicek di `readVerifiedJwtClaims` |
| D | `AUTH_JWT_AUDIENCE` | `String` | **Wajib** | *(tidak ada)* | Tidak | Standar Supabase: `authenticated` |
| D | `AUTH_JWT_ALLOWED_ALGORITHMS` | `List` | Opsional* | `ES256` (Cloud) / `HS256` (lokal) | Tidak | Cloud hanya `ES256`/`RS256` (`HS256` ditolak) |
| D | `AUTH_JWKS_CACHE_TTL_SECONDS` | `Int` | Opsional | `3600` (`1..86400`) | Tidak | TTL cache JWKS |
| D | `AUTH_CLOCK_SKEW_SECONDS` | `Int` | Opsional | `30` (`0..300`) | Tidak | Toleransi `exp`/`nbf` JWT |
| D | `AUTH_REQUIRE_EMAIL_VERIFIED` | `Bool` | Opsional | `true` | Tidak | **Prod guard:** wajib `true`; penegakan aktual di PostgreSQL `email_confirmed_at` |
| D | `AUTH_WEB_ORIGIN` | `HTTPS Origin` | Opsional | `null` | Tidak | Tidak digunakan pada target Android-first MVP |
| D | `AUTH_GOOGLE_ENABLED` | `Bool` | Opsional | `false` | Tidak | Default aman `false` |
| D | `AUTH_GOOGLE_PRODUCTION_VERIFIED` | `Bool` | Opsional | `false` | Tidak | Set `true` hanya setelah QA hosted A1–A4 lulus |
| D | `AUTH_RECOVERY_LINK_TTL_SECONDS` | `Int` | Opsional | `3600` (`1..86400`) | Tidak | Samakan dengan Email OTP Expiration Supabase |
| D | `AUTH_ANDROID_CERT_SHA256_FINGERPRINTS` | `List<String>` | Opsional | *(kosong)* | Tidak | SHA-256 sertifikat penandatangan APK (32 pasangan hex dipisah titik dua) untuk `/.well-known/assetlinks.json` |
| **E. Security** | `SECURITY_ALLOWED_HOSTS` | `List` | Opsional* | `*` | Tidak | Railway wajib `<domain>,healthcheck.railway.app` |
| E | `SECURITY_ENABLE_SECURITY_HEADERS` | `Bool` | Opsional | `true` | Tidak | Header keamanan HTTP |
| E | `TRUSTED_PROXY_IPS` | `List<IP>` | Opsional | `{}` | Tidak | IP literal saja (bukan CIDR); kosongkan di Railway |
| **F. CORS** | `CORS_ENABLED` | `Bool` | Opsional | `true` | Tidak | Android-only prod: `false` |
| F | `CORS_ALLOWED_ORIGINS` | `List` | Opsional* | `*` | Tidak | Dilarang `*` bersama `CORS_ALLOW_CREDENTIALS=true` |
| F | `CORS_ALLOWED_METHODS` | `List` | Opsional* | `GET,POST,PUT,PATCH,DELETE,OPTIONS` | Tidak | Token HTTP method valid |
| F | `CORS_ALLOWED_HEADERS` | `List` | Opsional* | `Origin,Content-Type,Accept,Authorization,Idempotency-Key` | Tidak | Dinormalisasi lowercase |
| F | `CORS_ALLOW_CREDENTIALS` | `Bool` | Opsional | `false` | Tidak | Ditolak jika origin `*` |
| F | `CORS_MAX_AGE_SECONDS` | `Int` | Opsional | `600` (`0..86400`) | Tidak | Cache preflight |
| **G. Rate Limit** | `RATE_LIMIT_ENABLED` | `Bool` | Opsional | `true` | Tidak | Rate limit in-memory per IP |
| G | `RATE_LIMIT_MAX_ENTRIES` | `Int` | Opsional | `10000` (`1..100000`) | Tidak | Kapasitas bucket IP |
| G | `RATE_LIMIT_WINDOW_SECONDS` | `Int` | Opsional | `60` (`1..86400`) | Tidak | Window umum |
| G | `RATE_LIMIT_MAX_REQUESTS` | `Int` | Opsional | `120` (`1..1000000`) | Tidak | Maks request umum per window |
| G | `AUTH_RATE_LIMIT_WINDOW_SECONDS` | `Int` | Opsional | `60` (`1..86400`) | Tidak | Window endpoint `/auth` |
| G | `AUTH_RATE_LIMIT_MAX_REQUESTS` | `Int` | Opsional | `15` (`1..1000000`) | Tidak | Maks request `/auth` per window |
| **H. Storage** | `STORAGE_BUCKET_NAME` | `String` | Opsional | `kantin-media` | Tidak | Bucket privat media (`kantin-avatars` dikunci di RLS SQL) |
| H | `STORAGE_PUBLIC_BASE_URL` | `HTTPS Uri` | Opsional | Auto `<URL>/storage/v1/object/public/<bucket>` | Tidak | Origin wajib sama dengan `SUPABASE_URL` |
| H | `STORAGE_MAX_UPLOAD_BYTES` | `Int` | Opsional | `2097152` (`1..1073741824`) | Tidak | Maks upload 2 MiB |
| H | `STORAGE_ALLOWED_IMAGE_TYPES` | `List` | Opsional* | `image/jpeg,image/png,image/webp` | Tidak | MIME gambar diizinkan |
| H | `STORAGE_MAX_FILES_PER_USER` | `Int` | Opsional | `200` (`1..100000`) | Tidak | Metadata kapasitas per pengguna |
| **I. Logging** | `LOG_LEVEL` | `Enum` | Opsional | `info` | Tidak | `debug`, `info`, `warning`, `error` |
| I | `LOG_FORMAT` | `Enum` | Opsional | `text` | Tidak | Dev: `text`; Staging/Prod: `json` |
| I | `LOG_REQUEST_ENABLED` | `Bool` | Opsional | `true` | Tidak | Log ringkasan request tanpa body/secret |
| I | `LOG_INCLUDE_STACK_TRACE` | `Bool` | Opsional | `false` | Tidak | **Prod guard:** wajib `false` di `production` |
| **J. Bow Wow AI** | `AI_PROVIDER_ENABLED` | `Bool` | Opsional | `false` | Tidak | Kill switch utama; default nonaktif (*fail-closed*, tanpa legacy conversational fallback) |
| J | `AI_FREE_TIER_VERIFIED` | `Bool` | Cond. | `false` | Tidak | Verifikasi kepatuhan Free Tier Rp0 tanpa billing tak terotorisasi |
| J | `AI_PRIVACY_AUDIENCE_VERIFIED` | `Bool` | Cond. | `false` | Tidak | Verifikasi kelayakan audiens dan privasi Bow Wow (`PRIV-DEC-03`) |
| J | `GEMINI_API_KEY` | `String` | Cond. | `""` | **YA** | API key server-only dari Google AI Studio |
| J | `GEMINI_API_BASE_URL` | `HTTPS Uri` | Cond. | `""` | Tidak | Dibatasi ketat ke `https://generativelanguage.googleapis.com/v1beta` |
| J | `GEMINI_MODEL` | `String` | Cond. | `gemini-3.5-flash-lite` | Tidak | Wajib termasuk explicit verified allowlist (`gemini-3.5-flash-lite`) |
| J | `AI_DAILY_USER_TOKEN_LIMIT` | `Int` | Opsional | `4000` (`1..1000000`) | Tidak | Override kuota harian user-visible token/Customer (kosongkan untuk memakai kebijakan DB `ai_quota_policies`) |
| J | `AI_PROJECT_DAILY_TOKEN_CAP` | `Int` | Cond. | `0` (`0..1000000000`) | Tidak | Batas token harian provider tingkat proyek; wajib `> 0` saat AI aktif (`AI_PROJECT_DAILY_CAP` lama sudah tidak digunakan) |
| J | `AI_MAX_OUTPUT_TOKENS` | `Int` | Opsional | `1024` (`64..8192`) | Tidak | Batas token output maksimal per turn |
| J | `AI_MAX_THINKING_RESERVE_TOKENS` | `Int` | Opsional | `1024` (`0..8192`) | Tidak | Cadangan token reasoning provider untuk reservasi |
| J | `AI_MAX_INPUT_CONTEXT_TOKENS` | `Int` | Opsional | `12000` (`1024..65536`) | Tidak | Batas atas konteks input penuh per pemanggilan provider |
| J | `AI_MAX_HISTORY_CONTEXT_TOKENS` | `Int` | Opsional | `6000` (`512..32768`) | Tidak | Batas token riwayat percakapan yang dikirim ke model |
| J | `AI_MAX_PROVIDER_TOKENS_PER_TURN` | `Int` | Opsional | `32000` (`2048..200000`) | Tidak | Batas total token provider per turn lintas iterasi |
| J | `AI_MAX_ITERATIONS` | `Int` | Opsional | `6` (`1..12`) | Tidak | Batas iterasi orkestrasi function calling per turn |
| J | `AI_MAX_TOOL_CALLS` | `Int` | Opsional | `12` (`1..24`) | Tidak | Batas jumlah eksekusi retrieval tool per turn |
| J | `AI_MAX_HISTORY_MESSAGES` | `Int` | Opsional | `20` (`0..50`) | Tidak | Jumlah maksimum pesan historis yang dimuat sebagai konteks |
| J | `AI_MAX_TURN_DURATION_SECONDS` | `Int` | Opsional | `25` (`5..55`) | Tidak | Deadline total pemrosesan satu turn Bow Wow |
| J | `AI_RESERVATION_TTL_SECONDS` | `Int` | Opsional | `90` (`30..600`) | Tidak | Masa kedaluwarsa reservasi kuota yang tidak selesai |
| J | `AI_PROJECT_RPM_LIMIT` | `Int` | Opsional | `15` (`1..600`) | Tidak | Batas RPM proyek untuk `generateContent` |
| J | `AI_COUNT_TOKENS_RPM_LIMIT` | `Int` | Opsional | `120` (`1..3000`) | Tidak | Batas RPM proyek untuk endpoint `countTokens` |
| J | `AI_REQUEST_TIMEOUT_SECONDS` | `Int` | Opsional | `12` (`3..30`) | Tidak | Timeout per request HTTP Gemini |
| J | `AI_CIRCUIT_BREAKER_THRESHOLD` | `Int` | Opsional | `3` (`1..20`) | Tidak | Ambang kegagalan beruntun untuk memicu circuit breaker |
| J | `AI_CIRCUIT_BREAKER_COOLDOWN_SECONDS` | `Int` | Opsional | `60` (`5..3600`) | Tidak | Lama cooldown circuit breaker |
| **K. Realtime/FCM** | `FCM_ENABLED` | `Bool` | Opsional | `false` | Tidak | **`BLOCKED`** di Railway — jika `true`, wajib 3 kredensial lengkap |
| K | `FCM_PROJECT_ID` | `String` | Cond. | `""` | Tidak | Firebase Project ID |
| K | `FCM_CLIENT_EMAIL` | `String` | Cond. | `""` | **YA** | **`BLOCKED`** oleh kebijakan GCP |
| K | `FCM_PRIVATE_KEY` | `String` | Cond. | `""` | **YA** | **`BLOCKED`** oleh kebijakan GCP (`\n` di-unescape) |
| K | `FCM_TOKEN_URI` | `HTTPS Uri` | Opsional | `https://oauth2.googleapis.com/token` | Tidak | Dibatasi ketat ke endpoint resmi Google OAuth2 |
| K | `FCM_API_BASE_URL` | `HTTPS Uri` | Opsional | `https://fcm.googleapis.com` | Tidak | Dibatasi ketat ke base URL resmi Google FCM v1 |
| K | `FCM_REQUEST_TIMEOUT_SECONDS` | `Int` | Opsional | `10` (`2..30`) | Tidak | Timeout HTTP FCM |
| K | `FCM_MAX_RETRY_ATTEMPTS` | `Int` | Opsional | `5` (`1..10`) | Tidak | Maks retry worker push |
| K | `FCM_WORKER_ENABLED` | `Bool` | Opsional | Ikuti `FCM_ENABLED` | Tidak | Ditolak jika `true` saat `FCM_ENABLED=false` |
| K | `FCM_WORKER_POLL_INTERVAL_SECONDS` | `Int` | Opsional | `3` (`1..60`) | Tidak | Interval poll worker |
| K | `REALTIME_SUPABASE_BROADCAST_ENABLED` | `Bool` | Opsional | `false` | Tidak | SSE `/v1/notifications/stream` tetap aktif tanpa flag ini |
| K | `REALTIME_SIGNAL_POLL_INTERVAL_MS` | `Int` | Opsional | `500` (`100..10000`) | Tidak | Interval poll broker SSE |
| K | `REALTIME_STREAM_HEARTBEAT_SECONDS` | `Int` | Opsional | `15` (`5..60`) | Tidak | Heartbeat `: ping` SSE |
| K | `REALTIME_SESSION_RECHECK_SECONDS` | `Int` | Opsional | `5` (`1..30`) | Tidak | Revalidasi sesi & rotasi topik (`R2`) |

*\*Variabel list menolak nilai kosong (`KEY=`).*

---

## 3. Profil Environment: Development vs Staging vs Production

| Aspek | Development (Lokal) | Staging (QA Hosted) | Production (Railway) |
| :--- | :--- | :--- | :--- |
| `APP_ENV` / `APP_DEBUG` | `development` / `true` | `staging` / `false` | `production` / **`false`** *(wajib)* |
| `SERVER_HOST` / `SERVER_PORT` | `127.0.0.1` / `8080` | `0.0.0.0` / *(unset, pakai `PORT`)* | `0.0.0.0` / *(unset, pakai `PORT`)* |
| `SUPABASE_*` | Proyek dev terisolasi (`sb_publishable_`, `sb_secret_`) | Proyek QA terisolasi | Proyek produksi terisolasi |
| `SUPABASE_PROJECT_REF` & URL turunan | Kosongkan (auto) | Kosongkan (auto) | Kosongkan (auto) |
| `AUTH_REQUIRE_EMAIL_VERIFIED` | `true` | `true` | **`true`** *(wajib)* |
| `AUTH_GOOGLE_ENABLED` / `*_PROD_VERIFIED` | `false` / `false` | `true` / `false` *(saat uji A1–A4)* | `false` / `false` *(set `true` pasca A1–A4)* |
| `SECURITY_ALLOWED_HOSTS` | `*` | `<qa-domain>,healthcheck.railway.app` | `<prod-domain>,healthcheck.railway.app` |
| `TRUSTED_PROXY_IPS` | *(kosong)* | *(kosong di Railway)* | *(kosong di Railway)* |
| `CORS_ENABLED` | `true` (`*`) | `false` *(Android-only)* | `false` *(Android-only)* |
| `LOG_LEVEL` / `LOG_FORMAT` / `STACK_TRACE` | `info` / `text` / `false` | `info` / `json` / `false` | `info` / `json` / **`false`** *(wajib)* |
| `AI_PROVIDER_ENABLED` | `false` | `false` *(atau `true` saat evaluasi terkontrol)* | `false` *(hingga seluruh 6 gerbang lulus)* |
| `FCM_ENABLED` / `FCM_WORKER_ENABLED` | `false` / `false` | `false` / `false` *(BLOCKED)* | `false` / `false` *(BLOCKED)* |
| `REALTIME_SUPABASE_BROADCAST_ENABLED` | `false` | `false` *(atau `true` saat uji R1–R2)* | `false` *(hingga R1–R2 lulus)* |

---

## 4. Checklist Konfigurasi Layanan Eksternal

### Supabase Dashboard
- **Project Settings → API Keys:** Ambil **Project URL** (`https://<20-char>.supabase.co`), **Publishable key** (`sb_publishable_...`), dan **Secret key** (`sb_secret_...`).
- **Project Settings → JWT Keys:** Pastikan proyek memakai **Asymmetric JWT Signing Key** (`ES256` atau `RS256`, bukan legacy `HS256`). Cocokkan field `"alg"` dari `https://<PROJECT_REF>.supabase.co/auth/v1/.well-known/jwks.json` dengan `AUTH_JWT_ALLOWED_ALGORITHMS`.
- **Authentication → Providers → Email:** Pastikan **Email = ON** dan **Confirm email = ON** (`AUTH-001`).
- **Authentication → Email / SMTP:** Konfigurasi custom SMTP, samakan **Email OTP Expiration** dengan `AUTH_RECOVERY_LINK_TTL_SECONDS` (`3600`), dan aktifkan **Secure Email Change**.
- **Authentication → URL Configuration → Redirect URLs:** Daftarkan `id.kantincerdas.oauth://auth/google?kc_state=*` dan `id.kantincerdas.oauth://auth/verify-email`.
- **Database Migrations:** Terapkan seluruh 14 migrasi berurutan di `server/supabase/migrations/` (`20261118000001_auth_initial.sql` hingga `20261207000002_bow_wow_conversation_management.sql`). Seluruh 14 migrasi telah diterapkan dan diverifikasi pada Supabase production (`PostgreSQL 17.12`, `Supabase CLI 3.5.0`).

### Google Cloud Console (OAuth)
- Daftarkan Authorized Redirect URI `https://<PROJECT_REF>.supabase.co/auth/v1/callback` pada Web Client OAuth.
- Masukkan Web Client ID dan Secret ke **Supabase Dashboard → Google Provider** (bukan ke `.env` Shelf dan bukan ke Flutter).

### Google AI Studio (Bow Wow / Gemini)
- Gunakan proyek Google AI Studio tanpa menautkan Cloud Billing yang tidak diotorisasi untuk menjaga target biaya Free Tier Rp0.
- Pastikan model allowlist `gemini-3.5-flash-lite` tersedia pada proyek dan catat kuota aktual dashboard untuk mengisi `AI_PROJECT_DAILY_TOKEN_CAP`.
- Detail aktivasi 6 gerbang tersedia di [AI_FUTURE_ACTIVATION.md](ai/AI_FUTURE_ACTIVATION.md).

### Firebase Console & Google Cloud IAM
- Package Android: `id.kantincerdas.app`.
- Kebijakan organisasi `iam.disableServiceAccountKeyCreation` tetap dipertahankan; biarkan `FCM_ENABLED=false` dan `FCM_WORKER_ENABLED=false` pada deployment Railway.

### Railway (Backend Hosting)
- Set `Root Directory = /server/backend` dan `Railway Config File Path = /server/backend/railway.json` (healthcheck `/v1/health`).
- Jangan menyetel `SERVER_PORT` di Railway Variables (`PORT` dinamis dipetakan oleh `docker-entrypoint.sh`).
- Sertakan `healthcheck.railway.app` pada `SECURITY_ALLOWED_HOSTS` bersama domain publik Railway.

---

## 5. Persyaratan Aktivasi & Keamanan Transport Eksternal

- **Google OAuth (`AUTH_GOOGLE_ENABLED=true`):** Di `production` wajib lulus seluruh matriks hosted A1–A4 (`AUTH-005A`) lalu set `AUTH_GOOGLE_PRODUCTION_VERIFIED=true`.
- **Bow Wow / Gemini AI (`AI_PROVIDER_ENABLED=true`):** Wajib memenuhi seluruh 6 gerbang `AiProviderConfig.validateActivation()` pada [ai_provider_config.dart](../../server/backend/lib/src/modules/ai/domain/ai_provider_config.dart). Apabila tidak memenuhi gerbang, sistem fail-closed secara aman dan mengarahkan pengguna ke fitur Pencarian Kantin utama tanpa legacy conversational fallback.
- **FCM HTTP v1 (`FCM_ENABLED=true`):** Berstatus **`BLOCKED`** untuk Railway dengan kebijakan GCP `iam.disableServiceAccountKeyCreation`. Jalur realtime default tetap berjalan penuh melalui SSE (`/v1/notifications/stream`) dan fallback REST.
- **Kebijakan Trusted Endpoint & Explicit No-Redirect (Bawaan, Tanpa Toggle Env):**
  - Endpoint eksternal dibatasi ketat pada konfigurasi: `https://generativelanguage.googleapis.com` (Gemini `v1beta`), `https://oauth2.googleapis.com/token` (Google OAuth2), dan `https://fcm.googleapis.com` (FCM HTTP v1), wajib HTTPS tanpa port alternatif, `userInfo`, query, maupun fragment.
  - Seluruh transport yang membawa kredensial (`IoAiHttpTransport`, `HttpFcmTransport`, dan `GoogleOAuth2TokenProvider`) menetapkan `followRedirects = false` secara eksplisit sehingga header kredensial tidak pernah diteruskan ke host redirect.

---

## 6. Validasi Konfigurasi Lokal (Tanpa Mencetak Secret)

```bash
chmod 600 server/backend/.env
git check-ignore -v server/backend/.env
cd server/backend
dart analyze --fatal-infos --fatal-warnings
dart test
```

Setelah server dijalankan secara lokal (`dart run bin/server.dart`), pastikan `GET http://127.0.0.1:8080/v1/health` mengembalikan HTTP `200` dengan `status: "ok"`.

---

## 7. Blocker Eksternal FCM pada Railway

Kebijakan GCP `iam.disableServiceAccountKeyCreation` melarang pembuatan static Service Account private key, sementara Railway tidak menyediakan native runtime OIDC workload identity token untuk GCP Workload Identity Federation. Opsi penyelesaian di luar konfigurasi backend saat ini:
- Tetap menggunakan SSE (`/v1/notifications/stream`) + REST fallback sebagai jalur realtime utama (aktif tanpa FCM dan biaya Rp0); atau
- Menjalankan worker push terpisah pada lingkungan GCP native dengan attached Service Account keyless (memerlukan keputusan hosting dan billing terpisah); atau
- Menggunakan proyek Firebase/GCP sah yang tidak dibatasi kebijakan organisasi tersebut sesuai ketentuan pemilik proyek.
