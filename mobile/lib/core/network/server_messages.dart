import '../l10n.dart';

/// The Indonesian text for an error [code] of the server. The [message] of the
/// server is used in English, and for a code without a text.
String serverMessage(String code, String message) =>
    tr(message, _indonesian[code] ?? message);

const _indonesian = <String, String>{
  'ACTION_NOT_PERMITTED': 'Tindakan ini tidak diizinkan.',
  'ACTION_NOT_UNDOABLE': 'Tindakan ini tidak bisa dibatalkan lagi.',
  'API_KEY_REQUIRED': 'Isi API key dari penyedia.',
  'BACKUP_DAMAGED': 'Berkas cadangan ini rusak.',
  'BACKUP_NOT_OPENED': 'Kata sandi salah, atau berkas cadangan rusak.',
  'BACKUP_TOO_LARGE': 'Berkas cadangan terlalu besar.',
  'BACKUP_TOO_NEW':
      'Cadangan ini dari versi JARVIS yang lebih baru. Perbarui aplikasi dulu.',
  'BUDGET_NOT_FOUND': 'Anggaran ini sudah tidak ada.',
  'CALENDAR_API_ERROR': 'Google Calendar menolak permintaan ini.',
  'CALENDAR_READ_ONLY':
      'Kalender ini hanya bisa dibaca. Hubungkan lewat Google untuk mengubahnya.',
  'CALENDAR_UPSTREAM_UNAVAILABLE':
      'Kalender sedang tidak bisa dihubungi. Coba lagi nanti.',
  'CATEGORY_EXISTS': 'Kategori dengan nama ini sudah ada.',
  'CATEGORY_IN_USE': 'Kategori ini masih dipakai.',
  'CATEGORY_NOT_FOUND': 'Kategori ini sudah tidak ada.',
  'CLASS_END_BEFORE_START': 'Jam selesai harus setelah jam mulai.',
  'CLASS_NOT_FOUND': 'Kuliah ini sudah tidak ada.',
  'CONVERSATION_NOT_FOUND': 'Percakapan ini sudah tidak ada.',
  'DATE_OUT_OF_RANGE': 'Tanggal ini terlalu jauh.',
  'DRIVE_FILE_NOT_FOUND': 'Berkas ini tidak ada di Google Drive.',
  'EMPTY_IMAGE': 'Foto ini kosong.',
  'EXERCISE_NOT_FOUND': 'Gerakan ini sudah tidak ada.',
  'GMAIL_API_ERROR': 'Gmail menolak permintaan ini.',
  'GMAIL_UPSTREAM_UNAVAILABLE':
      'Gmail sedang tidak bisa dihubungi. Coba lagi nanti.',
  'GOAL_NOT_FOUND': 'Target tabungan ini sudah tidak ada.',
  'HABIT_DAY_IN_FUTURE': 'Hari ini belum tiba.',
  'HABIT_NOT_FOUND': 'Kebiasaan ini sudah tidak ada.',
  'IMAGE_TOO_LARGE': 'Foto ini terlalu besar.',
  'INTEGRATION_NOT_CONNECTED':
      'Aplikasi ini belum terhubung. Buka Pengaturan, Aplikasi terhubung.',
  'INTEGRATION_REAUTH_REQUIRED':
      'Akun ini perlu dihubungkan lagi di Pengaturan, Aplikasi terhubung.',
  'INTEGRATION_UPSTREAM_UNAVAILABLE':
      'Layanan sedang tidak bisa dihubungi. Coba lagi nanti.',
  'INTERNAL_ERROR': 'Terjadi kesalahan di JARVIS. Coba lagi.',
  'INVALID_AMOUNT': 'Jumlah uang belum benar.',
  'INVALID_CREDENTIALS': 'Nama atau kata sandi salah.',
  'INVALID_CURRENT_PASSWORD': 'Kata sandi saat ini salah.',
  'INVALID_DATE_RANGE': 'Rentang tanggal belum benar.',
  'INVALID_ICS_URL': 'Tautan kalender ini tidak bisa dipakai.',
  'INVALID_IMAGE_CONTENT': 'Berkas ini bukan foto yang bisa dibaca.',
  'INVALID_IMAGE_FORMAT': 'Pakai foto JPG, PNG, atau WebP.',
  'INVALID_PARENT_TASK': 'Tugas utamanya tidak bisa dipakai.',
  'INVALID_PAYLOAD': 'Isi tindakan ini belum benar.',
  'INVALID_PROPOSAL_STATE': 'Tindakan ini sudah dijawab.',
  'INVALID_SCHEDULE': 'Jadwal ini belum benar.',
  'LLM_NOT_CONFIGURED':
      'Model AI belum diatur. Buka Pengaturan, lalu Model AI.',
  'LLM_PROVIDER_ERROR': 'Model AI tidak bisa menjawab. Coba lagi nanti.',
  'MEMORY_NOT_FOUND': 'Ingatan ini sudah tidak ada.',
  'NOTION_PAGE_NOT_FOUND': 'Halaman Notion ini tidak ditemukan.',
  'OAUTH_NOT_CONFIGURED': 'Siapkan Google client dulu.',
  'OAUTH_TOKEN_EXCHANGE_FAILED': 'Google menolak sambungan ini. Coba lagi.',
  'PASSWORD_UNCHANGED': 'Kata sandi baru sama dengan yang lama.',
  'PROPOSAL_NOT_FOUND': 'Tindakan ini sudah tidak ada.',
  'RATE_LIMIT_EXCEEDED': 'Terlalu banyak permintaan. Tunggu sebentar.',
  'RECURRING_NOT_FOUND': 'Transaksi berulang ini sudah tidak ada.',
  'REMINDER_IN_PAST': 'Pilih waktu yang akan datang.',
  'REMINDER_NOT_FOUND': 'Pengingat ini sudah tidak ada.',
  'ROUTINE_DISABLED': 'Rutinitas ini dimatikan.',
  'ROUTINE_NOT_FOUND': 'Rutinitas ini sudah tidak ada.',
  'SEMESTER_NOT_FOUND': 'Semester ini sudah tidak ada.',
  'SIGNUP_DISABLED': 'Pendaftaran ditutup di server ini.',
  'TASK_NOT_FOUND': 'Tugas ini sudah tidak ada.',
  'TOO_MANY_PAST_DATES': 'Tanggal mulainya terlalu jauh ke belakang.',
  'TRANSACTION_NOT_FOUND': 'Transaksi ini sudah tidak ada.',
  'TRANSFER_NOT_FOUND': 'Transfer ini sudah tidak ada.',
  'TRANSFER_SAME_WALLET': 'Pilih dua dompet yang berbeda.',
  'UNSUPPORTED_FILE_TYPE': 'Jenis berkas ini tidak bisa dibaca.',
  'USER_ALREADY_EXISTS': 'Nama pengguna atau email ini sudah dipakai.',
  'VALIDATION_ERROR': 'Isian belum benar. Periksa lagi.',
  'WALLET_ARCHIVED': 'Dompet ini sudah diarsipkan.',
  'WALLET_CURRENCY_MISMATCH': 'Mata uangnya tidak sama dengan dompet.',
  'WALLET_HAS_ACTIVE_RECURRING':
      'Dompet ini masih dipakai transaksi berulang.',
  'WALLET_IN_USE': 'Dompet ini sudah punya transaksi. Arsipkan saja.',
  'WALLET_IS_DEFAULT': 'Ini dompet utama. Pilih dompet utama lain dulu.',
  'WALLET_NAME_EXISTS': 'Dompet dengan nama ini sudah ada.',
  'WALLET_NOT_FOUND': 'Dompet ini sudah tidak ada.',
  'WORKOUT_DAY_IN_FUTURE': 'Hari ini belum tiba.',
  'WORKOUT_NOT_FOUND': 'Latihan ini sudah tidak ada.',
  'WORKOUT_SESSION_NOT_FOUND': 'Catatan latihan ini sudah tidak ada.',
};
