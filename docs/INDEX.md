# Indeks Dokumentasi — Kantin Cerdas

Peta navigasi utama untuk seluruh dokumentasi arsitektur, spesifikasi bisnis, panduan pengembangan, konfigurasi, infrastruktur, dan spesifikasi antarmuka Kantin Cerdas (`2.0.3+7`).

---

## 1. Arsitektur & Pengembangan

| Dokumen | Cakupan |
| :--- | :--- |
| [README Utama](../README.md) | Ringkasan produk, fitur per role, arsitektur sistem, stack & dependency terverifikasi, quick start, testing, dan versioning |
| [Arsitektur MVP Android](architecture/07_Arsitektur_MVP_Android.md) | Rancangan komponen, batas konsistensi data, transaksi checkout, operasional pesanan, realtime, dan catatan amendemen Bow Wow v2.0.3 |
| [Konfigurasi Backend](development/BACKEND_CONFIGURATION.md) | Referensi lengkap 92 environment variables Dart Shelf (`server/backend/.env.example`), profil lingkungan, dan safety guards |
| [Panduan Authentication & QA](AUTH.md) | Konfigurasi Supabase Auth, SMTP, Android App Links, Google OAuth PKCE, dan skenario pengujian A1–A4 |
| [Aktivasi Asisten AI Bow Wow](development/ai/AI_FUTURE_ACTIVATION.md) | Runbook 6 gerbang aktivasi fail-closed Google Gemini (`gemini-3.5-flash-lite`), kuota 4.000 token/hari, dan prosedur rollback |
| [Realtime & Push Notification](development/notifications/REALTIME_PUSH_FINALIZATION.md) | Finalisasi SSE, matriks 7 event push `ORDER-017A`, FCM data-only opt-in, serta status blocker autentikasi GCP/Railway |
| [Docker, CI/CD & Build APK](development/infra/DOCKER_CICD_PREPARATION_v2.0.0.md) | Multi-stage Dockerfile backend, pipeline GitHub Actions CI, konfigurasi Railway, dan prosedur build APK Android |
| [Pengujian & Kriteria Penerimaan](development/08_Pengujian_dan_Kriteria_Penerimaan.md) | Matriks skenario integrasi prioritas (A1–A4, K1–K3, O1–O4, P1, M1–M2, R1–R2, G1–G2, E1) dan keterlacakan 58 aturan bisnis |
| [Keputusan & Perubahan](development/09_Keputusan_dan_Perubahan.md) | Catatan keputusan teknis, amendemen `ORDER-013B`, `AUTH-005A`, dan amendemen v2.0.3 Bow Wow |
| [Inisialisasi Proyek Android *(Historis)*](development/10_Inisialisasi_Proyek_Android.md) | Catatan inisialisasi fondasi awal proyek Android (dilanjutkan oleh panduan aktif di `README.md`) |

---

## 2. Spesifikasi Bisnis (v1.0 + Catatan Amendemen)

| Modul | Dokumen | Catatan |
| :--- | :--- | :--- |
| Order | [01_Order_Business_Specification_v1.0.md](business/01_Order_Business_Specification_v1.0.md) | Mencakup amendemen `ORDER-013B` (`Gagal Diambil`) |
| Owner | [02_Owner_Business_Specification_v1.0.md](business/02_Owner_Business_Specification_v1.0.md) | Pengelolaan kantin, kategori, menu, arsip, dan operasional pesanan |
| Customer | [03_Customer_Business_Specification_v1.0.md](business/03_Customer_Business_Specification_v1.0.md) | Beranda, pencarian, keranjang satu kantin, checkout tunai, dan pengajuan Owner |
| Authentication | [04_Authentication_Business_Specification_v1.0.md](business/04_Authentication_Business_Specification_v1.0.md) | Mengikuti amendemen `KC-AUTH-AMEND-2026-11-20-01` pada [09_Keputusan_dan_Perubahan.md](development/09_Keputusan_dan_Perubahan.md) |
| Admin | [05_Admin_Business_Specification_v1.0.md](business/05_Admin_Business_Specification_v1.0.md) | Review pengajuan Owner, pengelolaan status akun, dan pengawasan kantin read-only |
| AI / Bow Wow | [06_AI_Food_Assistant_Business_Specification_v1.0.md](business/06_AI_Food_Assistant_Business_Specification_v1.0.md) | Arsip spesifikasi v1.0; mekanisme kuota & arsitektur aktif diamendemen oleh Bow Wow v2.0.3 |

---

## 3. Spesifikasi UI per Modul

### Referensi UI Bersama (`docs/ui/shared/`)

| Dokumen | Isi |
| :--- | :--- |
| [01_STATUS_DAN_SUMBER.md](ui/shared/01_STATUS_DAN_SUMBER.md) | Otoritas sumber dan ringkasan status spesifikasi desain |
| [02_SCOPE_DAN_ATURAN_RINGKAS.md](ui/shared/02_SCOPE_DAN_ATURAN_RINGKAS.md) | Ringkasan batasan produk dan aturan bisnis utama |
| [03_DESIGN_SYSTEM.md](ui/shared/03_DESIGN_SYSTEM.md) | Token tema (`KcTheme`), tipografi, spacing, dan pola navigasi |
| [04_NAVIGASI.md](ui/shared/04_NAVIGASI.md) | Peta navigasi antarlayar Customer, Owner, dan Admin |
| [05_KOMPONEN_BERSAMA.md](ui/shared/05_KOMPONEN_BERSAMA.md) | Pola komponen antarmuka bersama lintas layar |
| [06_STATES_LOADING_ERROR.md](ui/shared/06_STATES_LOADING_ERROR.md) | Penanganan state loading, empty, error, offline, dan uncertain result |
| [07_STATUS_PESANAN.md](ui/shared/07_STATUS_PESANAN.md) | Matriks transisi status pesanan, pembayaran tunai, dan aturan barcode |
| [08_KONTRAK_DATA_UI.md](ui/shared/08_KONTRAK_DATA_UI.md) | Field data konseptual yang diperlukan antarmuka dari backend |
| [09_COPY_DAN_FORMAT.md](ui/shared/09_COPY_DAN_FORMAT.md) | Konvensi teks UI, label status resmi, dan format harga rupiah |
| [10_QA_DAN_AKSESIBILITAS.md](ui/shared/10_QA_DAN_AKSESIBILITAS.md) | Checklist QA antarmuka dan aksesibilitas |
| [11_KOREKSI_DAN_OPEN_ISSUES.md](ui/shared/11_KOREKSI_DAN_OPEN_ISSUES.md) | Daftar koreksi aturan bisnis pada desain serta isu terbuka |

### Daftar Layar per Modul

| Modul | ID | Dokumen |
| :--- | :--- | :--- |
| **Auth** | Gateway | [ui/auth/00_GATEWAY.md](ui/auth/00_GATEWAY.md) · [ui/auth/00_README_MULAI_DI_SINI.md](ui/auth/00_README_MULAI_DI_SINI.md) |
| Auth | Design & States | [ui/auth/01_DESIGN_SYSTEM_RESPONSIVE.md](ui/auth/01_DESIGN_SYSTEM_RESPONSIVE.md) · [ui/auth/08_STATE_NAVIGASI_PENGUJIAN.md](ui/auth/08_STATE_NAVIGASI_PENGUJIAN.md) |
| Auth | `UI-AUTH-001` | [ui/auth/02_LOGIN_UI_AUTH_001.md](ui/auth/02_LOGIN_UI_AUTH_001.md) |
| Auth | `UI-AUTH-002A` | [ui/auth/03_REGISTRASI_LANGKAH_1_UI_AUTH_002A.md](ui/auth/03_REGISTRASI_LANGKAH_1_UI_AUTH_002A.md) |
| Auth | `UI-AUTH-002B` | [ui/auth/04_REGISTRASI_LANGKAH_2_UI_AUTH_002B.md](ui/auth/04_REGISTRASI_LANGKAH_2_UI_AUTH_002B.md) |
| Auth | `UI-AUTH-003` | [ui/auth/05_VERIFIKASI_EMAIL_UI_AUTH_003.md](ui/auth/05_VERIFIKASI_EMAIL_UI_AUTH_003.md) |
| Auth | `UI-AUTH-004A` | [ui/auth/06_LUPA_PASSWORD_UI_AUTH_004A.md](ui/auth/06_LUPA_PASSWORD_UI_AUTH_004A.md) |
| Auth | `UI-AUTH-004C` | [ui/auth/07_RESET_PASSWORD_UI_AUTH_004C.md](ui/auth/07_RESET_PASSWORD_UI_AUTH_004C.md) |
| **Customer** | `UI-CUSTOMER-001` | [ui/customer/UI-CUSTOMER-001_beranda_customer.md](ui/customer/UI-CUSTOMER-001_beranda_customer.md) |
| Customer | `UI-CUSTOMER-002` | [ui/customer/UI-CUSTOMER-002_detail_kantin_dan_daftar_menu.md](ui/customer/UI-CUSTOMER-002_detail_kantin_dan_daftar_menu.md) |
| Customer | `UI-CUSTOMER-003` | [ui/customer/UI-CUSTOMER-003_detail_menu.md](ui/customer/UI-CUSTOMER-003_detail_menu.md) |
| Customer | `UI-CUSTOMER-004` | [ui/customer/UI-CUSTOMER-004_keranjang.md](ui/customer/UI-CUSTOMER-004_keranjang.md) |
| Customer | `UI-CUSTOMER-005` | [ui/customer/UI-CUSTOMER-005_checkout_dan_konfirmasi_pesanan.md](ui/customer/UI-CUSTOMER-005_checkout_dan_konfirmasi_pesanan.md) |
| Customer | `UI-CUSTOMER-006` | [ui/customer/UI-CUSTOMER-006_detail_pesanan_timeline_dan_barcode.md](ui/customer/UI-CUSTOMER-006_detail_pesanan_timeline_dan_barcode.md) |
| Customer | `UI-CUSTOMER-007` | [ui/customer/UI-CUSTOMER-007_pesanan_aktif_dan_riwayat.md](ui/customer/UI-CUSTOMER-007_pesanan_aktif_dan_riwayat.md) |
| Customer | `UI-CUSTOMER-008` | [ui/customer/UI-CUSTOMER-008_pencarian_global.md](ui/customer/UI-CUSTOMER-008_pencarian_global.md) |
| Customer | `UI-CUSTOMER-009` | [ui/customer/UI-CUSTOMER-009_profil_customer.md](ui/customer/UI-CUSTOMER-009_profil_customer.md) |
| Customer | `UI-CUSTOMER-010` | [ui/customer/UI-CUSTOMER-010_pengajuan_pemilik_kantin.md](ui/customer/UI-CUSTOMER-010_pengajuan_pemilik_kantin.md) |
| Customer | `UI-CUSTOMER-011` | [ui/customer/UI-CUSTOMER-011_edit_profil_dan_pengaturan_akun.md](ui/customer/UI-CUSTOMER-011_edit_profil_dan_pengaturan_akun.md) |
| **AI (Bow Wow)** | `UI-AI-001` | [ui/ai/UI-AI-001_food_assistant_chat_dan_rekomendasi.md](ui/ai/UI-AI-001_food_assistant_chat_dan_rekomendasi.md) |
| **Owner** | `UI-OWNER-001` | [ui/owner/UI-OWNER-001_beranda_dan_navigasi_owner.md](ui/owner/UI-OWNER-001_beranda_dan_navigasi_owner.md) |
| Owner | `UI-OWNER-002` | [ui/owner/UI-OWNER-002_pembuatan_dan_pengelolaan_profil_kantin.md](ui/owner/UI-OWNER-002_pembuatan_dan_pengelolaan_profil_kantin.md) |
| Owner | `UI-OWNER-003` | [ui/owner/UI-OWNER-003_pengelolaan_kategori_menu_clean.md](ui/owner/UI-OWNER-003_pengelolaan_kategori_menu_clean.md) |
| Owner | `UI-OWNER-004` | [ui/owner/UI-OWNER-004_daftar_menu_tambah_edit_dan_arsip.md](ui/owner/UI-OWNER-004_daftar_menu_tambah_edit_dan_arsip.md) |
| Owner | `UI-OWNER-005` | [ui/owner/UI-OWNER-005_daftar_pesanan_owner.md](ui/owner/UI-OWNER-005_daftar_pesanan_owner.md) |
| Owner | `UI-OWNER-006` | [ui/owner/UI-OWNER-006_detail_pesanan_dan_tindakan_owner.md](ui/owner/UI-OWNER-006_detail_pesanan_dan_tindakan_owner.md) |
| Owner | `UI-OWNER-007` | [ui/owner/UI-OWNER-007_cari_dan_pindai_pesanan.md](ui/owner/UI-OWNER-007_cari_dan_pindai_pesanan.md) |
| Owner | `UI-OWNER-008` | [ui/owner/UI-OWNER-008_akun_owner_dan_beralih_ke_customer.md](ui/owner/UI-OWNER-008_akun_owner_dan_beralih_ke_customer.md) |
| **Admin** | `UI-ADMIN-001` | [ui/admin/UI-ADMIN-001_dashboard_dan_navigasi_admin_clean.md](ui/admin/UI-ADMIN-001_dashboard_dan_navigasi_admin_clean.md) |
| Admin | `UI-ADMIN-002` | [ui/admin/UI-ADMIN-002_daftar_dan_review_pengajuan_owner.md](ui/admin/UI-ADMIN-002_daftar_dan_review_pengajuan_owner.md) |
| Admin | `UI-ADMIN-003` | [ui/admin/UI-ADMIN-003_pengelolaan_pengguna_dan_aktivasi_kembali.md](ui/admin/UI-ADMIN-003_pengelolaan_pengguna_dan_aktivasi_kembali.md) |
| Admin | `UI-ADMIN-004` | [ui/admin/UI-ADMIN-004_daftar_dan_detail_kantin_read_only.md](ui/admin/UI-ADMIN-004_daftar_dan_detail_kantin_read_only.md) |
| Admin | `UI-ADMIN-005` | [ui/admin/UI-ADMIN-005_akun_admin_dan_pengaturan.md](ui/admin/UI-ADMIN-005_akun_admin_dan_pengaturan.md) |
