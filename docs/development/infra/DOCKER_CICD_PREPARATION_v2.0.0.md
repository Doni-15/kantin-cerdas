# Panduan Docker, CI/CD & Build APK — Kantin Cerdas

Dokumen ini merangkum konfigurasi container backend, pipeline GitHub Actions CI, persiapan deployment Railway, serta prosedur build Android APK untuk Kantin Cerdas (aplikasi Flutter `2.0.3+7`, paket backend `2.0.2`).

> **Catatan Status (v2.0.3):** Awalnya disusun saat preparasi infrastruktur v2.0.0 dan telah diselaraskan dengan konfigurasi aktual pada branch `main` (14 migrasi SQL telah diterapkan ke Supabase production `PostgreSQL 17.12` via `Supabase CLI 3.5.0`; verifikasi perangkat fisik dan konfigurasi rilis akhir tetap dijalankan terpisah oleh pemilik proyek).

---

## 1. Ringkasan Komponen Infrastruktur

| Komponen | Berkas | Keterangan |
| :--- | :--- | :--- |
| Backend Multi-Stage Dockerfile | `server/backend/Dockerfile`, `docker-entrypoint.sh`, `.dockerignore` | Build AOT `bin/server.dart` pada `dart:3.12.2` → `debian:13.6-slim`, non-root UID `10001`, memetakan Railway `PORT` → `SERVER_PORT` |
| GitHub Actions CI | `.github/workflows/ci.yml` | 6 job wajib (`hygiene`, `backend`, `sql-migrations`, `flutter`, `android-debug-apk`, `docker-backend`) dikunci oleh `CI Required Gate` |
| Workflow Distribusi APK QA Tim | `.github/workflows/apk-distribution-production.yml` | Workflow manual (`workflow_dispatch`) untuk build APK bertanda tangan QA tim; memerlukan penyelarasan `BUILD_NAME` sebelum distribusi produksi v2.0.3 |
| Railway CD Config-as-Code | `server/backend/railway.json` | 1 service modular monolith (`Root Directory = /server/backend`, `Railway Config File Path = /server/backend/railway.json`, healthcheck `/v1/health`) |
| Supabase Migrations | `server/supabase/migrations/*.sql` | 14 migrasi forward-only telah diterapkan ke Supabase production (`PostgreSQL 17.12`, `Supabase CLI 3.5.0`) |
| Production Keystore & Release Signing | `app/android/app/build.gradle.kts` | Paket distribusi `id.kantincerdas.app`; task `validateReleaseConfiguration` memvalidasi HTTPS, App Links, dan keystore non-debug |

---

## 2. Struktur Docker Backend & Build Lokal

### Toolchain & Base Image Terkunci
- **Builder:** `dart:3.12.2` (Debian 13.6 `trixie`), menggunakan `dart pub get --enforce-lockfile`.
- **Runtime:** `debian:13.6-slim`, memasang `ca-certificates`, menjalankan binary AOT dengan user non-root `appuser` (`10001:10001`).
- **Entrypoint Kanonis:** `ARG ENTRYPOINT=bin/server.dart` (mengaktifkan Health, Auth, Catalog, Owner, Customer, Admin, AI Bow Wow, dan Notifications dalam satu proses modular monolith).
- **Dukungan `PORT` Railway:** `docker-entrypoint.sh` memetakan `PORT` → `SERVER_PORT` bila `SERVER_PORT` kosong, menetapkan `SERVER_HOST=0.0.0.0`, lalu menjalankan `exec /app/bin/server` agar `SIGTERM` diterima PID 1. Jangan menyetel `SERVER_PORT` tetap di Railway Variables.
- **Keamanan Image:** `.dockerignore` mengecualikan `.env`, `.env.*`, `secrets/`, `*.jks`, `*.keystore`, `test/`, dan `.dart_tool/`.

### Perintah Build & Uji Lokal

```bash
# Build image backend lokal (default ENTRYPOINT=bin/server.dart)
docker build -f server/backend/Dockerfile -t kantin-cerdas-backend:local server/backend

# Jalankan container lokal menggunakan file environment QA lokal di luar Git
docker run --rm -p 18080:18080 \
  --env-file <path-ke-file-env-lokal> \
  -e PORT=18080 \
  kantin-cerdas-backend:local
```

---

## 3. Pipeline CI GitHub Actions (`.github/workflows/ci.yml`)

- **Trigger:** `push` dan `pull_request` pada `main` (dan `rebuild/clean-start`), serta `workflow_dispatch`.
- **Versi Terkunci:** Dart `3.12.2`, Flutter `3.44.9` (`stable`), Java `17`, PostgreSQL `16` (service container disposable), dengan `--enforce-lockfile`.
- **6 Job Wajib + Gerbang Akhir:**
  1. `hygiene`: memeriksa tidak ada file secret/keystore/Firebase ter-track, memindai pola secret, serta menjalankan `git diff --check -- . ':!*.md'`.
  2. `backend`: `dart pub get --enforce-lockfile`, `dart analyze --fatal-infos --fatal-warnings`, `dart test test/architecture/architecture_boundary_test.dart`, dan `dart test`.
  3. `sql-migrations`: menerapkan `provider_schema.sql`, seluruh 14 migrasi berurutan, dan 11 suite SQL (`auth.sql`, `owner.sql`, `catalog_compat.sql`, `customer.sql`, `admin.sql`, `ai.sql`, `ai_catalog_select_v2.sql`, `bow_wow.sql`, `bow_wow_conversation_management.sql`, `realtime_push.sql`, `fcm_session_bindings.sql`, serta `qa_pgtap.sql` jika `pgTAP` tersedia) pada `postgres:16`.
  4. `flutter`: `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub --fatal-infos --fatal-warnings lib test`, dan `flutter test --no-pub`.
  5. `android-debug-apk`: build `flutter build apk --debug --no-pub`, menghitung `SHA256SUMS.txt`, dan mengunggah artefak uji.
  6. `docker-backend`: membangun `server/backend/Dockerfile`, memverifikasi `UID != 0`, ketiadaan `/app/.env`, pemetaan `PORT=18080`, healthcheck `/v1/health`, dan penolakan `Host` tidak sah (HTTP `403`).
  7. `ci-gate` (`CI Required Gate`): hanya lulus apabila seluruh 6 job berstatus `success`.

---

## 4. Konfigurasi Railway (`server/backend/railway.json`)

- **Konfigurasi Service:**
  - `Source Repo`: `Doni-15/kantin-cerdas`, `Branch`: `main`
  - `Root Directory`: `/server/backend`
  - `Railway Config File Path`: `/server/backend/railway.json`
  - Healthcheck: `GET /v1/health` (timeout 30 detik, `ON_FAILURE` max 5 retries, 1 replica)
- **Variabel Utama:**
  - Set `APP_ENV`, `APP_DEBUG=false`, `LOG_FORMAT=json`, `LOG_INCLUDE_STACK_TRACE=false`, `AUTH_REQUIRE_EMAIL_VERIFIED=true`, `AUTH_JWT_AUDIENCE=authenticated`, `AUTH_JWT_ALLOWED_ALGORITHMS=ES256`, `CORS_ENABLED=false`, dan `SECURITY_ALLOWED_HOSTS=<domain-railway-aktual>,healthcheck.railway.app`.
  - Jangan menyetel `SERVER_PORT` dan biarkan `TRUSTED_PROXY_IPS` kosong.
  - Simpan `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`, serta secret opsional lain melalui Railway Variables.
  - Default aman layanan opt-in: `AI_PROVIDER_ENABLED=false`, `AI_FREE_TIER_VERIFIED=false`, `AI_PRIVACY_AUDIENCE_VERIFIED=false`, `AI_PROJECT_DAILY_TOKEN_CAP=0`, `FCM_ENABLED=false`, `FCM_WORKER_ENABLED=false`, `REALTIME_SUPABASE_BROADCAST_ENABLED=false`. Lihat [BACKEND_CONFIGURATION.md](../BACKEND_CONFIGURATION.md) dan [AI_FUTURE_ACTIVATION.md](../ai/AI_FUTURE_ACTIVATION.md).

---

## 5. Sinkronisasi Supabase Hosted

1. Terapkan seluruh 14 migrasi `server/supabase/migrations/*.sql` secara berurutan (`20261118000001_auth_initial.sql` hingga `20261207000002_bow_wow_conversation_management.sql`). **Jangan** menerapkan `server/supabase/tests/fixtures/provider_schema.sql` ke proyek hosted.
2. Pastikan SMTP, asymmetric JWT (`ES256`), Redirect URLs (`id.kantincerdas.oauth://auth/google?kc_state=*`, `id.kantincerdas.oauth://auth/verify-email`), dan template email mengikuti [docs/AUTH.md](../../AUTH.md).
3. Jalankan uji penerimaan hosted `A1`–`A4` sebelum mengaktifkan Google OAuth produksi (`AUTH_GOOGLE_PRODUCTION_VERIFIED=true`).

---

## 6. Build APK Android

Gunakan Flutter `3.44.9`, Dart `3.12.2`, Android SDK `36`, NDK `28.2.13676358`, dan Java `17`. Package distribusi adalah `id.kantincerdas.app`.

### Distribusi dan QA Hosted

Siapkan `KC_RELEASE_STORE_FILE` (path absolut keystore di luar repo), `KC_RELEASE_STORE_PASSWORD`, `KC_RELEASE_KEY_ALIAS`, dan `KC_RELEASE_KEY_PASSWORD` pada environment proses Gradle (tidak dimasukkan ke `--dart-define`).

```sh
cd app
flutter build apk --release --no-pub \
  --dart-define=API_BASE_URL="$KC_DISTRIBUTION_SHELF_URL" \
  --dart-define=AUTH_EMAIL_LINK_HOST="$KC_DISTRIBUTION_AUTH_HOST"
```

Tambahkan `--dart-define=AUTH_GOOGLE_ENABLED=true` dan `--dart-define=SUPABASE_URL=...` hanya pada lingkungan yang sudah terkonfigurasi. Verifikasi sertifikat APK menggunakan `apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk` dan catat checksum dengan `sha256sum`.

### Release-Mode QA Lokal (Loopback)

```sh
cd app
flutter build apk --release --no-pub \
  --dart-define=KC_LOCAL_QA=true \
  --dart-define=API_BASE_URL=http://10.0.2.2:18859
```

Profil ini memakai debug signing, paket `id.kantincerdas.app.localqa`, dan skema callback `id.kantincerdas.localqa.oauth`. Kosongkan `AUTH_EMAIL_LINK_HOST` dan `SUPABASE_URL`, serta biarkan `AUTH_GOOGLE_ENABLED=false`.

---

## 7. Checklist Aktivasi Rilis

- [ ] Seluruh job `.github/workflows/ci.yml` (`CI Required Gate`) berstatus `success` pada commit rilis di `main`.
- [ ] Branch Protection pada `main` mewajibkan status check `CI Required Gate`.
- [ ] Seluruh 14 migrasi SQL diterapkan dan diverifikasi pada Supabase target (telah terverifikasi pada Supabase production `17.12` via `Supabase CLI 3.5.0`).
- [ ] Service Railway terhubung dengan konfigurasi aman dan probe `/v1/health` mengembalikan HTTP `200`.
- [ ] Workflow distribusi APK diselaraskan versinya sebelum publikasi rilis distribusi dan diverifikasi pada perangkat Android fisik.
