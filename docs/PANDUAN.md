# Panduan pemakaian JARVIS

JARVIS adalah asisten pribadi untuk Android. Tugas, pengingat, kebiasaan, jadwal kelas, catatan, dan keuangan ada di satu tempat. Semuanya bisa diisi sendiri, atau disuruhkan ke asisten setelah layanan AI dihubungkan.

[English](USER_GUIDE.md)

## Daftar isi

1. [Memasang dan memperbarui](#1-memasang-dan-memperbarui)
2. [Pertama kali dibuka](#2-pertama-kali-dibuka)
3. [Menghubungkan layanan AI](#3-menghubungkan-layanan-ai)
4. [Beranda](#4-beranda)
5. [Rencana](#5-rencana)
6. [Kalender](#6-kalender)
7. [Kebiasaan dan olahraga](#7-kebiasaan-dan-olahraga)
8. [Kuliah dan sekolah](#8-kuliah-dan-sekolah)
9. [Catatan](#9-catatan)
10. [Keuangan](#10-keuangan)
11. [Asisten](#11-asisten)
12. [Membagikan ke JARVIS](#12-membagikan-ke-jarvis)
13. [Widget dan suara cepat](#13-widget-dan-suara-cepat)
14. [Tampilan dan kunci](#14-tampilan-dan-kunci)
15. [Cadangan dan pemulihan](#15-cadangan-dan-pemulihan)
16. [Privasi](#16-privasi)
17. [Masalah yang sering terjadi](#17-masalah-yang-sering-terjadi)

Menu bawah berisi **Beranda**, **Rencana**, **JARVIS** (chat), **Kebiasaan**, dan **Keuangan**. Dua ikon di atas Beranda membuka **Semua fitur** dan **Pengaturan**. Bila nama asisten diganti, nama barunya muncul menggantikan "JARVIS".

## 1. Memasang dan memperbarui

JARVIS memerlukan Android 7.0 ke atas pada HP ARM 64-bit.

### Memasang

1. Unduh APK dari [rilis terbaru](https://github.com/NanCyfeuy/jarvis/releases/latest).
2. Buka berkasnya. Bila Android bertanya, izinkan pemasangan dari sumber itu.

### Memperbarui

1. Buat [cadangan](#15-cadangan-dan-pemulihan) dulu.
2. Unduh APK baru dan pasang **menimpa** yang lama. Data tetap ada.
3. Jangan pernah menghapus (uninstall) JARVIS tanpa cadangan. Menghapus aplikasi ikut menghapus data di HP.

## 2. Pertama kali dibuka

### Menyimpan semuanya di HP ini

1. Di layar pertama, pakai **Pakai HP ini**.
2. Isi **Nama Anda (boleh kosong)** dan **Nama asisten Anda (boleh kosong)** bila mau. Keduanya boleh kosong.
3. Tekan **Mulai**. Tidak perlu akun atau server.

Bila punya cadangan dari HP lain, tekan **Pulihkan cadangan** di layar pertama.

### Memakai server sendiri

1. Tekan **Hubungkan ke server**. Ini hanya untuk server JARVIS yang Anda jalankan sendiri.
2. Isi **Alamat server** lalu tekan **Periksa**.
3. Masuk, atau buat akun pemilik di server baru.

## 3. Menghubungkan layanan AI

1. Buka **Pengaturan**, lalu **Model AI**.
2. Pilih layanan: Google (Gemini, ada yang gratis), OpenAI, Anthropic, atau OpenRouter. Untuk Ollama sendiri atau layanan lain, pilih **Layanan lain**.
3. Buat kunci di situs layanan itu, lalu salin.
4. Tempel di **Kunci API** dan tekan **Periksa dan simpan**.

Chat, permintaan suara, membaca foto dan struk, meringkas catatan, serta membuat kartu hafalan dari catatan memerlukan layanan AI. Tugas, pengingat, kebiasaan, olahraga, kelas, nilai, kartu hafalan, catatan, dan keuangan jalan tanpa AI.

## 4. Beranda

Beranda menampilkan hari Anda: jadwal, tugas terdekat, to-do, olahraga, kebiasaan, dan pengeluaran. Lingkaran menunjukkan seberapa banyak hari ini sudah selesai. Tarik halaman ke bawah untuk memuat ulang.

### Memilih susunan

1. Buka **Pengaturan**, lalu **Tampilan beranda**. Tekan lama judul **Beranda** juga membukanya.
2. Di **Susunan**, pilih **Daftar**, **Petak**, atau **Garis hari**. Garis hari mengurutkan semuanya menurut jam, tanpa pengeluaran dan tinjauan minggu.

### Mengatur bagian dan gerakan

1. Pada susunan Daftar atau Petak, seret pegangan sebuah bagian untuk memindahkannya.
2. Pakai sakelarnya untuk menampilkan atau menyembunyikan.
3. Di **Gerakan**, pilih **Penuh**, **Sedikit**, atau **Mati**.

## 5. Rencana

### Menambah tugas

1. Buka **Rencana**, tab **Tugas**.
2. Tekan **+**.
3. Tulis tugasnya. Tambahkan tenggat, kategori, prioritas, atau pengingat bila perlu.
4. Tekan **Simpan**.

### Memecah tugas menjadi langkah

1. Buka tugasnya.
2. Tekan **Tambah langkah** dan tulis. Ulangi untuk tiap langkah.

### Menulis to-do

1. Buka **Rencana**, tab **To-do**.
2. Ketik di **Tulis to-do**. Hal kecil hari ini dipisahkan dari **Lain kali**.
3. Sentuh lingkarannya bila sudah selesai.

### Memasang pengingat

1. Buka **Rencana**, tab **Pengingat**.
2. Tekan **+**.
3. Isi **Judul** dan pilih **Kapan**.
4. Pilih **Ulangi** bila berulang, lalu tekan **Simpan**.

Notifikasinya punya tombol **Selesai** dan **Tunda 10 menit**.

## 6. Kalender

Buka lewat **Semua fitur**, lalu **Jadwal**, atau tombol **Kalender** di Beranda. Bisa beralih antara **Bulan** dan **7 hari**.

### Menambah kegiatan

1. Tekan **+**, lalu **Kegiatan**.
2. Isi **Nama** dan **Tanggal**, serta jam atau **Seharian**.
3. Tambahkan tempat, catatan, pengingat, atau pengulangan bila mau.
4. Tekan **Simpan**. Bisa tanpa internet.

### Menghubungkan kalender ponsel ini

Cara ini membawa kegiatan ke Google Calendar tanpa masuk akun Google di JARVIS.

1. Buka **Pengaturan**, lalu **Aplikasi terhubung**.
2. Pada Google Calendar, tekan **Kalender ponsel ini**.
3. Beri izin kalender dan pilih kalendernya.
4. Bila halaman menawarkan **Izinkan akun**, tekan supaya perubahan lebih cepat sampai.

Kegiatan ditulis ke kalender itu, perubahan di sana masuk kembali, dan halaman kalender juga menampilkan acara lainnya.

### Menghubungkan dengan masuk akun Google

Ini memerlukan Google OAuth client milik Anda sendiri.

1. Di **Aplikasi terhubung**, tekan **Siapkan Google** dan isi client ID serta secret mengikuti teks di layar itu.
2. Tekan **Hubungkan** lalu masuk.

**Pakai tautan kalender** hanya membaca kalender lewat alamat iCal, tidak bisa mengubahnya.

## 7. Kebiasaan dan olahraga

### Menambah kebiasaan

1. Buka **Kebiasaan** dan tekan **+**.
2. Isi **Nama**, lalu pilih **Ikon** dan **Warna**. **Semua simbol** membuka daftar lengkap dengan pencarian; **Pilih sendiri** untuk meracik warna.
3. Pilih **Hari** dan, bila mau, **Pengingat**.
4. Matikan **Dipakai di chat JARVIS** bila kebiasaan ini tidak boleh dikirim ke AI. Kebiasaan yang masih tersembunyi bisa diizinkan sekaligus lewat **Izinkan** di bawah daftar.
5. Tekan **Simpan**. Tandai tiap hari lewat lingkarannya.

### Mencatat olahraga

1. Buka **Kebiasaan**, tab **Olahraga**.
2. Saat baru mulai, tekan **Lihat contoh rencana** lalu **Pakai rencana ini**, atau **Buat sendiri**.
3. Tekan **Mulai latihan** dan tandai tiap set yang sudah dikerjakan. Setelah satu set, waktu istirahat dihitung mundur.
4. Untuk gerakan dalam detik, seperti plank, sentuh set yang masih kosong untuk menjalankan timernya. Tekan lama untuk menandainya tanpa timer.
5. Tekan **Simpan latihan**. Ringkasannya muncul: durasi, jumlah set, rekor, dan beda tiap gerakan dari latihan sebelumnya. Dari riwayat, ringkasan dibuka lewat ikon grafik.

**Beban** dipilih di halaman ubah gerakan: **Beban tubuh** (tanpa kg), **Beban**, atau **Beban tambahan**. Angka di bawah tanda set, misalnya 10 × 40 kg, bisa disentuh untuk mengubah repetisi atau detik dan kg set itu; **Sama untuk set berikutnya** menyalinnya ke set setelahnya. Tombol kg bergerak 2,5 kg (tekan lama 0,5 kg) atau angkanya diketik. Di tampilan Klasik ada satu tombol kg untuk semua set. Set yang mengalahkan hasil terbaik Anda diberi tanda piala.

Alat sedang dipakai orang lain? Di menu gerakan pilih **Ganti untuk hari ini**; rencana latihannya tidak berubah. Menu ini tidak ada di tampilan Klasik.

**Pemanasan** dan **Pendinginan** diatur di formulir latihan; tombol **Tambah pemanasan dan pendinginan** mengisi daftar siap pakai sesuai otot yang dilatih. Saat latihan, tekan **Mulai** di barisnya: semua gerakan berjalan berurutan dengan jeda 5 detik, dengan **Jeda**, **Berikutnya**, dan **Berhenti**. Barisnya bisa juga dicentang sendiri atau dilewati. Keduanya tidak dihitung sebagai set.

Timer tetap berjalan saat Anda pindah halaman. Satu baris kecil di bawah layar menunjukkan waktunya; sentuh untuk kembali ke latihan. Kembali dari halaman latihan tidak menghapus isian: latihannya ada di **Lanjutkan**. Untuk membuangnya, tekan **Buang**.

Ikon jam di halaman latihan membuka pengaturannya: empat **Tampilan** (Daftar, Layar penuh, Kartu aktif, dan Klasik), lama istirahat, getar, bunyi, dan aba-aba 3-2-1. Baris **Suara** di sana memilih nada timer, sama dengan grup **Timer latihan** di Suara notifikasi. Tampilan Klasik memakai satu tanda per gerakan tanpa istirahat. Tiap gerakan bisa punya waktu istirahat sendiri di halaman ubahnya.

### Kesehatan, jurnal, dan pencapaian

Semuanya ada di **Semua fitur**.

- **Kesehatan**: catat tidur, air minum, dan berat badan.
- **Jurnal**: tulis tentang hari Anda dan pilih suasana hatinya.
- **Minggu Anda** dan **Statistik**: melihat kembali minggu ini dan membandingkan hari-hari Anda. Statistik dihitung tanpa AI.
- **Pencapaian**: poin, lencana, dan target Anda sendiri lewat **Tambah target**.
- **Cari**: menemukan isi dari seluruh aplikasi.

## 8. Kuliah dan sekolah

Halaman ini ada di **Semua fitur**. Satu sakelar di sana bisa menyembunyikan semua fitur akademik.

### Mengisi jadwal kelas

1. Buka **Kelas** dan tekan **Mulai dari semester**.
2. Isi nama, mulai kelas, dan kelas terakhir, lalu **Simpan**.
3. Tekan **Kelas baru**, pilih **Mata pelajaran**, hari dan jam, lalu **Simpan**.

### Menyimpan nilai

1. Buka **Nilai** dan tekan **Tambah nilai**.
2. Pilih **Mata pelajaran**, atau **Semester lama, cukup IPS-nya**.
3. Tekan **Pasang target IPK** untuk menentukan target. **Simulasi** menunjukkan nilai yang masih dibutuhkan.

### Belajar dengan kartu hafalan

1. Buka **Kartu hafalan** dan tekan **Dek baru**.
2. Buka dek itu, tekan **Kartu baru**, isi pertanyaan dan jawaban.
3. Saat ada kartu yang perlu diulang, mulai mengulang, tekan **Lihat jawaban**, lalu **Lupa**, **Sulit**, **Ingat**, atau **Mudah**.

### Fokus

1. Buka **Fokus**. Pilih tugas atau kategori bila mau.
2. Tekan **Mulai fokus**. **Jeda** dan **Selesai** mengatur sesi.
3. **Jam belajar** menampilkan totalnya.

## 9. Catatan

### Menulis catatan

1. Buka **Semua fitur**, lalu **Catatan**, dan tekan **Catatan baru**.
2. Tulis judul dan isi. Pakai tombol untuk judul bagian, butir daftar, baris centang, foto, tebal, miring, atau coret.
3. Mengetik `- ` atau `1. ` memulai daftar.

### Memindahkan baris dan foto

1. Seret pegangan baris, judul bagian, atau foto untuk memindahkannya.
2. Seret tanda pada baris daftar ke samping untuk menjorokkan atau mengembalikannya.

### Merapikan catatan

1. Di dalam catatan, buka **Lainnya** untuk **Warna**, **Arsipkan**, atau letak baris yang dicentang.
2. Di daftar, tekan lama untuk memilih beberapa catatan.
3. Buka **Arsip** untuk melihat yang diarsipkan.

## 10. Keuangan

### Menambah dompet dan transaksi

1. Buka **Keuangan**, tab **Dompet**, dan tekan **Tambah dompet**.
2. Tekan **+** untuk menambah transaksi.
3. Pilih **Pengeluaran**, **Pemasukan**, atau **Transfer**.
4. Isi jumlah, keterangan, dompet, dan kategori, lalu **Simpan**.

**Ringkasan**, **Transaksi**, dan **Grafik** menunjukkan ke mana uang pergi. Ikon mata menyembunyikan jumlah.

### Anggaran, target tabungan, dan transaksi rutin

1. Tekan **Lainnya** (titik tiga) di Keuangan.
2. Pilih **Anggaran**, lalu **Tambah anggaran**.
3. Pilih **Target tabungan**, lalu **Tambah target tabungan**. Target hanya mencatat kemajuan; saldo dompet tidak berubah.
4. Pilih **Transaksi rutin** untuk sewa, gaji, dan hal lain yang berulang.

### Utang dan patungan

1. Buka **Semua fitur**, lalu **Utang**.
2. Tekan **Catat**, pilih **Dipinjam orang** atau **Saya pinjam**, isi siapa dan jumlahnya, lalu **Simpan**.
3. Buka sebuah utang untuk mencatat pembayarannya.
4. Untuk biaya bersama, tekan **Bagi tagihan**, tambahkan orangnya, pilih **Sama rata** atau **Beda-beda**.

### Langganan

1. Buka **Semua fitur**, lalu **Langganan**.
2. Tekan **Tambah langganan**.
3. Isi nama, jumlah, seberapa sering, tanggal berikutnya, dan pengingat.
4. Saat jatuh tempo, tandai **Sudah dibayar** atau **Lewati**.

### Ekspor ke CSV

1. Di Keuangan, tekan **Lainnya**, lalu **Ekspor CSV**.
2. Pilih periode dan dompet, ekspor, lalu simpan atau bagikan berkasnya.

## 11. Asisten

### Chat dengan teks, suara, atau foto

1. Buka **JARVIS** di menu bawah.
2. Ketik lalu tekan tombol kirim, atau pakai mikrofon dan bicara.
3. Untuk bertanya soal gambar, tekan **Tambah foto** (paling banyak lima), lalu kirim.

Tekan lama pesan Anda untuk menyalinnya atau **Edit dan kirim lagi**.

### Jawaban bersuara

1. Buka **Pengaturan**, lalu **Jawaban bersuara**.
2. Pilih kapan jawaban dibacakan, suara, kecepatan, dan bahasa bicara.

### Menyetujui, mengurungkan, dan mengatur izin

1. Baca kartu tindakan. Tekan **Setujui**, **Ubah**, atau **Tolak** bila ditanya.
2. Untuk yang sudah dijalankan, **Urungkan** membatalkannya bila tombolnya ada.
3. Di **Pengaturan**, **Izin tindakan**, sakelar yang menyala berarti JARVIS bertanya dulu. Yang dimatikan langsung dikerjakan dan bisa dibatalkan di chat. Menghapus selalu bertanya.

### Ingatan

1. Buka **Pengaturan**, lalu **Ingatan**.
2. Baca, tambah, ubah, atau hapus hal yang diingat asisten.
3. Matikan **Dipakai di chat** untuk menyimpan ingatan tanpa dipakai.

### Ringkasan hari dan rutinitas

Buka **Pengaturan**, lalu **Ringkasan dan rutinitas**. Di sana ada ringkasan hari ini, **Pindai struk**, dan **Rutinitas baru** untuk hal yang dijalankan JARVIS secara berkala.

## 12. Membagikan ke JARVIS

### Membagikan teks, tautan, atau gambar

1. Di aplikasi lain, tekan Bagikan dan pilih **JARVIS**.
2. Pilih **Tanya JARVIS**, **Simpan sebagai catatan**, atau, untuk teks, **Jadikan tugas atau to-do**.

Paling banyak lima gambar yang diambil. Tidak ada yang disimpan atau dikirim sebelum Anda memilih.

### Mencatat struk atau tangkapan layar pembayaran

Memerlukan layanan AI.

1. Bagikan **satu** gambar ke JARVIS.
2. Pilih **Catat uang dari gambar ini**.
3. **Periksa jumlah dan arahnya** (pengeluaran atau pemasukan) sebelum disimpan.
4. Pilih dompet dan kategori, lalu **Simpan**. Muncul peringatan bila ada catatan serupa di hari itu.

## 13. Widget dan suara cepat

### Menambah widget

1. Buka daftar widget di layar utama HP dan cari JARVIS.
2. Pilih **Hari ini**, **Kelas berikutnya**, atau **To-do**.

### Bicara dari luar aplikasi

1. Buka **Pengaturan**, lalu **Suara cepat**.
2. Tekan **Tambah ke layar utama** atau **Tambah ke setelan cepat**.
3. Sentuh, lalu bicara. Panel kecil muncul di atas aplikasi yang sedang dibuka.

## 14. Tampilan dan kunci

### Mengubah tampilan

Di **Pengaturan**:

1. **Tampilan**: ikut HP, terang, atau gelap.
2. **Warna**: pilih warna utama, atau **Pilih sendiri**.
3. **Bahasa**: Indonesia, Inggris, atau ikut HP.
4. **Ukuran tampilan**: perkecil atau perbesar semuanya.

### Mengunci aplikasi

1. Buka **Pengaturan**, lalu **Kunci aplikasi**.
2. Nyalakan **Kunci JARVIS**.
3. Di **Buka dengan**, pilih **Kunci HP** atau **PIN aplikasi**.
4. Pilih **Kunci lagi setelah**.

## 15. Cadangan dan pemulihan

Berlaku bila data disimpan di HP ini.

### Membuat cadangan

1. Buka **Pengaturan**, **Cadangan**, lalu **Buat cadangan**.
2. Buat kata sandi minimal 8 karakter. Kata sandi yang lupa tidak bisa dipulihkan.
3. Tekan **Simpan cadangan** atau **Bagikan saja**.
4. Simpan salinannya di luar HP, misalnya lewat **Kirim salinan**.

Di **Cadangkan otomatis** Anda bisa memilih folder dan seberapa sering. Cadangan otomatis dibuat saat JARVIS dibuka, dan tetap di HP sampai salinannya dikirim.

### Memulihkan

1. Buka **Pengaturan**, **Cadangan**, **Pulihkan cadangan** (atau dari layar pertama).
2. Pilih berkasnya dan isi kata sandinya.
3. Isi berkas itu **menggantikan semua** isi JARVIS di HP ini.

## 16. Privasi

- Dengan **Pakai HP ini**, data disimpan di HP.
- Pertanyaan ke asisten dikirim ke penyedia AI Anda beserta data yang diperlukan untuk menjawab, termasuk foto yang Anda kirim. Dengan Ollama sendiri, semuanya tetap di mesin Anda.
- Isi jurnal hanya dikirim saat Anda membicarakan jurnal.
- Suara diubah menjadi teks oleh layanan suara HP, yang mungkin memakai internet.
- Aplikasi terhubung (Google, Notion) saling bertukar data dengan layanan tersebut.
- Kunci API disimpan terenkripsi, dan aplikasi hanya menampilkan karakter terakhirnya.

## 17. Masalah yang sering terjadi

### Pengingat tidak berbunyi

1. Buka **Semua fitur**, lalu **Pengingat**.
2. Bila tertulis **Notifikasi belum diizinkan** atau **Alarm tepat waktu belum diizinkan**, tekan **Izinkan**.
3. Bila ada yang belum terpasang, tekan **Pasang lagi**.
4. Periksa **Pengaturan**, **Suara notifikasi**, serta volume dan mode Jangan Ganggu di HP.

### AI tidak menjawab

1. Periksa sambungan internet.
2. Buka **Pengaturan**, **Model AI**, lalu tekan **Uji sambungan**.
3. Bila gagal, pakai **Ganti kunci** atau pilih model lain. Layanan yang sibuk atau kuota habis perlu ditunggu.

### Aplikasi lambat dibuka setelah diperbarui

1. Tunggu selama tertulis **Menyiapkan JARVIS...**. Pembukaan pertama setelah pembaruan memang lebih lama.
2. Bila tertulis **JARVIS gagal dimulai**, tekan **Mulai ulang**. **Salin rincian** menyalin pesan kesalahannya.

### Suara tidak jalan

1. Izinkan mikrofon untuk JARVIS di setelan HP.
2. Periksa internet; layanan suara HP mungkin memerlukannya.
3. Di **Pengaturan**, **Jawaban bersuara**, periksa bahasa bicara.

### Widget kosong

Buka JARVIS sekali. Isi widget diambil dari aplikasi.
