# Kantin Cerdas v2.0.0 — Dataset presentasi (staging)

Basis schema: `Doni-15/kantin-cerdas`, commit `a0f66ae26b1dd0716f84bb41d03d679e32563088`, migration sampai `20261130000001_fcm_session_bindings.sql`. File SQL belum dijalankan terhadap PostgreSQL atau Supabase hosted. Jangan jalankan pada database produksi atau project berisi data sensitif. Ambil backup/snapshot staging terlebih dahulu dan periksa bahwa seluruh migration sudah diterapkan.

## Urutan eksekusi

1. **01_admin.sql** — SQL Editor Supabase staging. Mempromosikan akun `donisimamora15@gmail.com` yang sudah terverifikasi. Tidak membuat akun baru atau mengubah password, email, dan role internal `authenticated`. Pemeriksaan membatalkan transaksi apabila akun tidak ditemukan, tidak terverifikasi, diblokir, mempunyai stan, pesanan aktif, atau pengajuan pending. Logout dan login kembali, cek dashboard Admin. Query akhir juga melaporkan total Admin lama tanpa menghapus mereka.
2. **02_create_demo_accounts.py** — buat 30 akun yang benar-benar dapat login melalui Auth Admin API. Jalankan dari folder paket ini di terminal (bukan SQL Editor). Buat virtual environment dengan `python -m venv .venv`, aktifkan dengan `source .venv/bin/activate`, instal SDK resmi dengan `python -m pip install supabase`, lalu `python 02_create_demo_accounts.py`. Masukkan URL staging, secret/service_role key hanya pada prompt tersembunyi, dan password demo yang telah disepakati. Jangan menaruh key atau password dalam repo, source Flutter, atau screenshot. Semua akun awalnya Customer; 10 akan dipromosikan di tahap berikutnya. Bila pembuatan berhenti sebagian, rerun dengan password yang sama; akun bertanda sama dilewati tanpa reset password. Akun yang bentrok tetapi tidak termasuk dataset menyebabkan script berhenti. Lakukan login satu Customer untuk mengonfirmasi Auth sebelum lanjut.
3. **03_catalog_and_applications.sql** — SQL Editor. Menggunakan RPC `kc_admin_review_application` untuk 10 persetujuan dan 5 penolakan sehingga role dan audit log konsisten; 5 pengajuan menunggu review. Membuat 10 stan, 4 kategori per stan, 10 menu per kategori, dan 7 jadwal per stan. Harga dan ketersediaan bervariasi. Nama kampus `Kampus Demo` sengaja fiktif. Foto belum ada; tidak membuat referensi file storage palsu. Jalankan sekali; script berhenti bila akun sudah mempunyai data domain. Periksa `05_verify.sql` dan login sebagai Owner dan Admin.
4. **04_orders.sql** — SQL Editor. Membuat 630 order, 1.260 item snapshot, dan riwayat status valid; tiap Customer utama memiliki 10 order di setiap enam status terminal, dan 1 order di setiap tiga status aktif. Seluruh Owner mendapat 63 order (60 historis dan 3 aktif). Histori disimulasikan dalam rentang waktu sejak provisioning akun dan stan; tidak mengubah tanggal Auth. Tidak membuat checkout attempt fiktif, tidak mengirim push notification, tidak mengubah keranjang. Trigger realtime asli tetap aktif sehingga akan menghasilkan sinyal; jalankan sebelum pengukuran dengan klien demo tidak terhubung. Script berhenti bila sudah ada order demo. Sequence checkout tidak di-reset, dan batas 9999 dijaga karena implementasi checkout memakai `lpad(...,4,'0')`; sequence dapat maju meski transaksi dibatalkan. Jangan jalankan saat ada transaksi nyata aktif pada database.
5. **05_verify.sql** — pemeriksaan read-only, bisa dijalankan kapan saja. Setelah tahap 04, 20 Customer, 10 Owner, 1 Admin dalam cohort; 10 disetujui, 5 pending, 5 ditolak; 40 kategori masing-masing 10 menu; 630 order. Dua query terakhir seharusnya tidak mengembalikan baris. Uji login, splash, katalog, dan seluruh halaman pesanan pada tiga role. Catat waktu startup, error, timeout, dan akses data setelah batas halaman pertama.

## Akun demo

Semua alamat sintetis memakai domain `example.com` (tidak mengirim email ke alamat nyata).

| Kelompok | Email | Jumlah |
|---|---|---:|
| Customer dengan riwayat | `kc.demo.customer01@example.com` sampai `kc.demo.customer10@example.com` | 10 |
| Customer pending | `kc.demo.pending01@example.com` sampai `kc.demo.pending05@example.com` | 5 |
| Customer ditolak | `kc.demo.rejected01@example.com` sampai `kc.demo.rejected05@example.com` | 5 |
| Owner | `kc.demo.owner01@example.com` sampai `kc.demo.owner10@example.com` | 10 |
| Admin | akun yang sudah terdaftar | 1 |

Password akun demo: gunakan nilai yang disepakati di chat. Password Admin tetap asli. Domain demo tidak cocok untuk menguji pengiriman email atau Google Sign-In.

## Batasan dan keamanan

- Data demo ditandai di `auth.users.raw_app_meta_data.kc_demo_dataset = 'kc-demo-v2-20261205'`, bukan metadata yang dapat diubah pengguna. Jangan gunakan shared password ini di production. Batasi akses staging, jangan bagikan akun Admin, dan rotasi/nonaktifkan akun demo setelah presentasi.
- SQL tidak menonaktifkan RLS, constraint, atau trigger. Data historis berupa fixture yang dimasukkan langsung, bukan hasil checkout real. Uji transaksi nyata dari aplikasi tetap diperlukan.
- Tidak ada script penghapusan destruktif. `order_items` dan `admin_action_logs` memiliki trigger immutable sehingga penghapusan cascade biasa tidak selalu berhasil. Gunakan snapshot/lingkungan terisolasi untuk reset; jangan menonaktifkan proteksi untuk pembersihan. Perubahan promosi Admin pada akun lama dapat ditinjau terpisah.
- Jangan menjalankan ulang tahap 03 atau 04 jika sudah sukses. Jika SQL gagal, periksa exception dan status transaksi dahulu. Akun Auth yang dibuat via API tidak berada dalam transaksi SQL dan bisa tetap ada saat tahap domain gagal.
- Tidak ada klaim pengujian database atau login berhasil. Python hanya diperiksa sintaksnya di lingkungan penyusunan; belum diuji dengan SDK/live Auth. SQL ditinjau terhadap migration repository, bukan schema live. Uji di staging dan verifikasi setiap tahap sebelum lanjut.
