# Gateway ke Spesifikasi UI Authentication

> Referensi 9 dokumen layar Authentication berada di folder ini. Baca `00_README_MULAI_DI_SINI.md` terlebih dahulu sebelum meninjau layar Authentication.

## Status desain

- `02_LOGIN_UI_AUTH_001.md`: **UI-AUTH-001 FINAL · LOCKED**.
- Registrasi Langkah 1/2, Verifikasi Email, Lupa/Reset Password, dan matriks state: **DRAFT / visual pernah disukai**, belum di-LOCK secara eksplisit.
- Jangan keliru menganggap status bisnis AUTH-001 s.d. AUTH-005A yang LOCKED berarti semua UI Auth juga LOCKED.

## Aturan bisnis terbaru yang harus dibaca terpisah

- `docs/business/04_Authentication_Business_Specification_v1.0.md` berisi AUTH-001 sampai AUTH-005A: registrasi Customer, verifikasi email sekali sebelum dapat memesan, 2 langkah termasuk foto wajib, login Google, reset link, sesi akun, perubahan profil aman.
- **Keputusan berlaku:** [KC-AUTH-AMEND-2026-11-20-01](../../development/09_Keputusan_dan_Perubahan.md#keputusan-teknis-yang-menjadi-acuan) mengizinkan linking otomatis bawaan Supabase. UI mengikuti status dari Shelf. Rilis Google menunggu A1–A4.
- Supabase Auth login memerlukan pemeriksaan profil/role/status berdasarkan user ID dari token sah; jangan hanya memercayai string email.
- Aset logo dan font (`PlusJakartaSans`) tersedia di `app/assets/` dan terdaftar di `app/pubspec.yaml`.

## Urutan Membaca

Baca `../../INDEX.md`, `../shared/03_DESIGN_SYSTEM.md`, lalu `02_LOGIN_UI_AUTH_001.md` (atau layar lainnya) dan `08_STATE_NAVIGASI_PENGUJIAN.md`.

Pertahankan spesifikasi layar Authentication yang telah disetujui; catat setiap penyesuaian kebutuhan bisnis sebelum mengubah desain layar.
