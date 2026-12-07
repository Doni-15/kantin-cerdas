---
id: UI-AI-001
module: ai
design_status: ACCEPTED_V2_0_3
revision: 2026-12-07
target: Android-first
document_type: screen-ui-spec
business_rule_refs: [AI-001, AI-002, AI-003, AI-004, AI-005, AI-006, AI-006A, AI-006B]
---

# UI-AI-001 — Asisten AI Bow Wow (Multi-Conversation & Rekomendasi)

> Referensi desain dan perilaku layar asisten AI **Bow Wow** (v2.0.3). Lihat juga `../../INDEX.md`, `../shared/03_DESIGN_SYSTEM.md`, `../shared/06_STATES_LOADING_ERROR.md`, dan [AI_FUTURE_ACTIVATION.md](../../development/ai/AI_FUTURE_ACTIVATION.md).

## Tujuan dan Akses
Percakapan kuliner natural dan rekomendasi menu berdasarkan katalog nyata melalui Google Gemini native function calling (6 generic retrieval tools read-only). Asisten tidak pernah mengubah keranjang atau mengeksekusi checkout.

**Titik masuk:** FAB asisten pada root Customer; subhalaman chat penuh tanpa bottom navigation.

## Struktur Layar & Navigasi Adaptif
- **Viewport Mobile (`< 840dp`):** AppBar memuat tombol Kembali, identitas **Bow Wow** beserta judul percakapan aktif, tombol Riwayat (membuka left `Drawer` tanpa edge swipe), dan tombol Percakapan Baru (*New Chat*).
- **Viewport Lebar (`>= 840dp`):** Persistent left sidebar untuk daftar riwayat percakapan berdampingan dengan area chat utama yang memiliki batas lebar konten terukur agar bubble balasan dan kartu rekomendasi tetap proporsional.
- **Panel Riwayat Percakapan:** Pencarian riwayat server-side, pengelompokan tanggal `Asia/Jakarta` (*Hari ini*, *Kemarin*, *7 hari terakhir*, *Lebih lama*), paginasi riwayat, aksi **Ganti Judul** (validasi 1–80 Unicode code points, menjaga `updated_at`), serta aksi **Hapus Percakapan** dengan dialog konfirmasi.
- **Indikator Kuota:** Menampilkan kuota token harian terverifikasi dari backend (**4.000 user-visible tokens/hari**, reset 00.00 WIB, berbagi kuota antar-percakapan pada akun yang sama).
- **Area Percakapan:** Gelembung pesan Customer dan balasan Bow Wow dengan kartu rekomendasi menu read-only (**Lihat Detail**), paginasi pesan historis dengan preservasi posisi scroll, serta indikator jujur bila pesan berasal dari cache lokal sebelum rekonsiliasi server.
- **Composer Pesan:** Placeholder ringkas `"Tanya Bow Wow..."`, satu baris saat kosong dan meluas dinamis saat teks panjang, aman terhadap keyboard, mencegah double-send saat turn berlangsung.

## Interaksi Utama

| Elemen / Tindakan | Perilaku yang Diwajibkan |
| :--- | :--- |
| Kirim pertanyaan | Backend memeriksa idempotency, gerbang aktivasi, kuota pengguna (4.000 token/hari), dan batas proyek sebelum memanggil model; 1 active turn per percakapan. |
| Percakapan Baru (New Chat) | Memulai draft percakapan independen tanpa mereset kuota harian; penekanan berulang pada draft kosong tidak membuat entri ganda. |
| Buka / Lanjutkan Percakapan | Memuat riwayat server-authoritative dengan konteks terisolasi per percakapan; membuka, mencari, atau mengganti judul tidak memotong kuota dan tidak mengubah urutan aktivitas (`updated_at`). |
| Lihat Detail | Membuka halaman detail menu nyata (`UI-CUSTOMER-003`) berdasarkan ID menu terverifikasi; mutasi keranjang/checkout hanya dilakukan Customer. |
| Kuota habis / AI nonaktif | Tidak ada legacy conversational fallback; tampilkan status kuota/reset secara ringkas dengan tombol **Buka Pencarian Kantin** (`/customer/search`) dan riwayat percakapan tetap dapat dibaca. |

## State Layar

| Kondisi | Perilaku UI |
| :--- | :--- |
| `loading` / in-flight | Indikator pemrosesan tampil, double-send dicegah; perpindahan percakapan tetap aman dari race respons. |
| Kuota harian habis (`0` token tersisa) | Informasi sisa kuota dan waktu reset 00.00 WIB tampil ringkas tanpa pengulangan berlebih; composer nonaktif; tombol **Buka Pencarian Kantin** tersedia; tombol Riwayat tetap aktif. |
| Provider nonaktif / batas proyek tercapai | Mode fail-closed aman dengan tombol **Buka Pencarian Kantin**; tidak pernah melakukan upgrade berbayar otomatis. |
| Timeout / uncertain result | Idempotency-Key yang sama dipertahankan untuk retry aman; kuota direkonsiliasi dari status server authoritative. |
| Menu tidak cocok / Habis / Tutup | Tidak mengarang menu fiktif; status keterpesanan ditampilkan jujur sesuai fakta katalog. |
| Offline | Ketikan pengguna tidak hilang; pesan gangguan jaringan tampil jelas. |

## Guard dan Batasan
- **AI-001 – AI-005:** Rekomendasi yang dapat dipesan wajib berasal dari kantin terbit, Buka, Owner aktif, menu Tersedia, tidak diarsipkan, dan mematuhi batas anggaran Customer; tidak membuat klaim alergi/nutrisi/sertifikasi tanpa data terverifikasi; tidak ada mutasi keranjang/pesanan oleh AI.
- **Amendemen v2.0.3:** Kuota 4.000 user-visible tokens/Customer/hari (reset 00.00 WIB, tanpa rollover), batas token proyek terpisah, tanpa legacy conversational fallback, dan dukungan penuh light/dark theme.

**Rujukan bisnis & keputusan:** `AI-001`–`AI-006B`, [09_Keputusan_dan_Perubahan.md](../../development/09_Keputusan_dan_Perubahan.md#amendemen-v203--arsitektur-asisten-ai-bow-wow--manajemen-multi-percakapan).
