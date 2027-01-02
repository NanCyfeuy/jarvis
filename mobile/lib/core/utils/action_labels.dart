import '../l10n.dart';

String _words(String key) {
  final words = key.replaceAll(RegExp('[_.]+'), ' ').trim();
  return words.isEmpty ? key : words[0].toUpperCase() + words.substring(1);
}

/// What an action does, in the words of the app.
String actionName(String action) => switch (action) {
  'create_task' => tr('Create a task', 'Membuat tugas'),
  'update_task' => tr('Change a task', 'Mengubah tugas'),
  'delete_task' => tr('Delete a task', 'Menghapus tugas'),
  'propose_task_breakdown' => tr(
    'Split a task into steps',
    'Memecah tugas menjadi langkah',
  ),
  'create_reminder' => tr('Set a reminder', 'Membuat pengingat'),
  'update_reminder' => tr('Change a reminder', 'Mengubah pengingat'),
  'delete_reminder' => tr('Delete a reminder', 'Menghapus pengingat'),
  'create_note' => tr('Write a note', 'Membuat catatan'),
  'update_note' => tr('Change a note', 'Mengubah catatan'),
  'delete_note' => tr('Delete a note', 'Menghapus catatan'),
  'create_debt' => tr('Write down a debt', 'Mencatat utang'),
  'update_debt' => tr('Change a debt', 'Mengubah utang'),
  'delete_debt' => tr('Delete a debt', 'Menghapus utang'),
  'record_debt_payment' => tr(
    'Record a payment of a debt',
    'Mencatat pembayaran utang',
  ),
  'delete_debt_payment' => tr(
    'Delete a payment of a debt',
    'Menghapus pembayaran utang',
  ),
  'create_subscription' => tr('Add a subscription', 'Menambah langganan'),
  'update_subscription' => tr('Change a subscription', 'Mengubah langganan'),
  'delete_subscription' => tr('Delete a subscription', 'Menghapus langganan'),
  'mark_subscription' => tr('Mark a subscription', 'Menandai langganan'),
  'pay_subscription' => tr(
    'Record a payment of a subscription',
    'Mencatat pembayaran langganan',
  ),
  'skip_subscription' => tr(
    'Skip a date of a subscription',
    'Melewati tagihan langganan',
  ),
  'reopen_subscription' => tr(
    'Take back a payment of a subscription',
    'Membatalkan pembayaran langganan',
  ),
  'use_subscription' => tr(
    'Mark a subscription as used',
    'Menandai langganan masih dipakai',
  ),
  'log_water' => tr('Record glasses of water', 'Mencatat air minum'),
  'log_sleep' => tr('Record sleep', 'Mencatat tidur'),
  'log_weight' => tr('Record weight', 'Mencatat berat badan'),
  'delete_sleep' => tr('Delete a night', 'Menghapus catatan tidur'),
  'delete_weight' => tr('Delete a weight', 'Menghapus catatan berat'),
  'delete_health_entry' => tr(
    'Delete a night or a weight',
    'Menghapus catatan tidur atau berat',
  ),
  'update_health_settings' => tr(
    'Change the goals of the health log',
    'Mengubah target kesehatan',
  ),
  'write_journal' => tr('Write in the journal', 'Menulis jurnal'),
  'delete_journal' => tr(
    'Delete a day of the journal',
    'Menghapus jurnal sehari',
  ),
  'split_bill' => tr('Split a bill', 'Membagi tagihan'),
  'delete_bill' => tr('Delete a split bill', 'Menghapus patungan'),
  'save_memory_explicit' => tr(
    'Remember what you ask it to',
    'Mengingat yang Anda minta',
  ),
  'save_memory_implicit' => tr(
    'Remember things on its own',
    'Mengingat atas inisiatif sendiri',
  ),
  'save_memory' ||
  'create_memory' => tr('Remember something', 'Menyimpan ingatan'),
  'update_memory' => tr('Change a memory', 'Mengubah ingatan'),
  'delete_memory' => tr('Delete a memory', 'Menghapus ingatan'),
  'record_transaction' => tr('Record a transaction', 'Mencatat transaksi'),
  'update_transaction' => tr('Change a transaction', 'Mengubah transaksi'),
  'delete_transaction' => tr('Delete a transaction', 'Menghapus transaksi'),
  'transfer_between_wallets' => tr(
    'Transfer between wallets',
    'Memindahkan uang antar dompet',
  ),
  'update_transfer' => tr('Change a transfer', 'Mengubah transfer'),
  'delete_transfer' => tr('Delete a transfer', 'Menghapus transfer'),
  'set_budget' => tr('Set a budget', 'Mengatur anggaran'),
  'delete_budget' => tr('Delete a budget', 'Menghapus anggaran'),
  'create_wallet' => tr('Add a wallet', 'Menambah dompet'),
  'update_wallet' => tr('Change a wallet', 'Mengubah dompet'),
  'delete_wallet' => tr('Delete a wallet', 'Menghapus dompet'),
  'reorder_wallets' => tr('Reorder the wallets', 'Mengurutkan dompet'),
  'create_category' => tr('Add a category', 'Menambah kategori'),
  'update_category' => tr('Change a category', 'Mengubah kategori'),
  'delete_category' => tr('Delete a category', 'Menghapus kategori'),
  'create_savings_goal' => tr('Add a savings goal', 'Menambah target tabungan'),
  'update_savings_goal' => tr(
    'Change a savings goal',
    'Mengubah target tabungan',
  ),
  'delete_savings_goal' => tr(
    'Delete a savings goal',
    'Menghapus target tabungan',
  ),
  'create_recurring_transaction' => tr(
    'Add a recurring transaction',
    'Menambah transaksi berulang',
  ),
  'update_recurring_transaction' => tr(
    'Change a recurring transaction',
    'Mengubah transaksi berulang',
  ),
  'delete_recurring_transaction' => tr(
    'Delete a recurring transaction',
    'Menghapus transaksi berulang',
  ),
  'create_routine' => tr('Add a routine', 'Menambah rutinitas'),
  'update_routine' => tr('Change a routine', 'Mengubah rutinitas'),
  'delete_routine' => tr('Delete a routine', 'Menghapus rutinitas'),
  'run_routine' => tr('Run a routine', 'Menjalankan rutinitas'),
  'create_own_goal' => tr('Add a goal', 'Menambah target'),
  'update_own_goal' => tr('Change a goal', 'Mengubah target'),
  'delete_own_goal' => tr('Delete a goal', 'Menghapus target'),
  'create_habit' => tr('Add a habit', 'Menambah kebiasaan'),
  'update_habit' => tr('Change a habit', 'Mengubah kebiasaan'),
  'delete_habit' => tr('Delete a habit', 'Menghapus kebiasaan'),
  'mark_habit' => tr('Mark a habit', 'Menandai kebiasaan'),
  'start_focus' => tr('Start to focus', 'Memulai fokus'),
  'control_focus' => tr(
    'Pause, resume or stop the focus',
    'Menjeda, melanjutkan, atau menghentikan fokus',
  ),
  'delete_focus_session' => tr(
    'Delete a focus session',
    'Menghapus sesi fokus',
  ),
  'add_cards' => tr('Add flash cards', 'Menambah kartu hafalan'),
  'create_card_deck' => tr('Add a deck of cards', 'Menambah dek kartu'),
  'update_card_deck' => tr('Change a deck of cards', 'Mengubah dek kartu'),
  'delete_card_deck' => tr('Delete a deck of cards', 'Menghapus dek kartu'),
  'update_card' => tr('Change a flash card', 'Mengubah kartu hafalan'),
  'delete_card' => tr('Delete a flash card', 'Menghapus kartu hafalan'),
  'set_grade_target' => tr('Set the grade target', 'Mengatur target IPK'),
  'set_grade' => tr('Store a grade', 'Mencatat nilai'),
  'create_grade' => tr('Add a grade', 'Menambah nilai'),
  'update_grade' => tr('Change a grade', 'Mengubah nilai'),
  'delete_grade' => tr('Delete a grade', 'Menghapus nilai'),
  'create_earlier_semester' => tr(
    'Add an earlier semester',
    'Menambah semester lama',
  ),
  'update_earlier_semester' => tr(
    'Change an earlier semester',
    'Mengubah semester lama',
  ),
  'delete_earlier_semester' => tr(
    'Delete an earlier semester',
    'Menghapus semester lama',
  ),
  'create_semester' => tr('Add a semester', 'Menambah semester'),
  'update_semester' => tr('Change a semester', 'Mengubah semester'),
  'delete_semester' => tr('Delete a semester', 'Menghapus semester'),
  'add_events' => tr('Add activities', 'Menambah kegiatan'),
  'create_event' => tr('Add an activity', 'Menambah kegiatan'),
  'update_event' => tr('Change an activity', 'Mengubah kegiatan'),
  'delete_event' => tr('Delete an activity', 'Menghapus kegiatan'),
  'create_class' => tr('Add a class', 'Menambah kelas'),
  'add_classes' => tr('Add classes', 'Menambah jadwal kelas'),
  'update_class' => tr('Change a class', 'Mengubah kelas'),
  'delete_class' => tr('Delete a class', 'Menghapus kelas'),
  'record_workout' => tr('Record a training', 'Mencatat latihan'),
  'create_workout' => tr('Add a workout', 'Menambah latihan'),
  'update_workout' => tr('Change a workout', 'Mengubah latihan'),
  'delete_workout' => tr('Delete a workout', 'Menghapus latihan'),
  'create_exercise' => tr('Add an exercise', 'Menambah gerakan'),
  'update_exercise' => tr('Change an exercise', 'Mengubah gerakan'),
  'delete_exercise' => tr('Delete an exercise', 'Menghapus gerakan'),
  'set_exercise_load' => tr(
    'Change the load of an exercise',
    'Mengubah jenis beban gerakan',
  ),
  'delete_workout_session' => tr(
    'Delete a training from the history',
    'Menghapus catatan latihan',
  ),
  'create_email_draft' => tr('Draft an email', 'Membuat draf email'),
  'update_account' => tr('Change the account', 'Mengubah akun'),
  'change_password' => tr('Change the password', 'Mengganti kata sandi'),
  'integration.connected' => tr('Connect an app', 'Menghubungkan aplikasi'),
  'integration.disconnected' => tr('Disconnect an app', 'Memutus aplikasi'),
  'send_email' => tr('Send an email', 'Mengirim email'),
  'create_calendar_event' => tr('Add an event', 'Membuat acara'),
  'update_calendar_event' => tr('Change an event', 'Mengubah acara'),
  'delete_calendar_event' => tr('Delete an event', 'Menghapus acara'),
  _ => _words(action),
};

/// What a tool of the assistant does. A tool that this version does not know
/// gets words that fit any.
String toolName(String tool) {
  final known = switch (tool) {
    'list_tasks' => tr('Look at the tasks', 'Melihat tugas'),
    'list_habits' => tr('Look at the habits', 'Melihat kebiasaan'),
    'mark_habit' => tr('Mark a habit', 'Menandai kebiasaan'),
    'list_classes' => tr('Look at the classes', 'Melihat jadwal kelas'),
    'list_reminders' => tr('Look at the reminders', 'Melihat pengingat'),
    'list_workouts' => tr('Look at the workouts', 'Melihat latihan'),
    'list_notes' || 'read_note' => tr('Look at the notes', 'Melihat catatan'),
    'list_card_decks' ||
    'read_card_deck' => tr('Look at the flash cards', 'Melihat kartu hafalan'),
    'update_flash_cards' => tr('Change flash cards', 'Mengubah kartu hafalan'),
    'delete_item' => tr('Delete something', 'Menghapus'),
    'list_grades' => tr('Look at the grades', 'Melihat nilai'),
    'list_debts' => tr('Look at the debts', 'Melihat utang'),
    'list_subscriptions' || 'list_recurring_transactions' => tr(
      'Look at the subscriptions',
      'Melihat langganan',
    ),
    'list_wallets' ||
    'list_transactions' ||
    'get_finance_summary' ||
    'get_finance_stats' => tr('Look at the money', 'Melihat keuangan'),
    'get_study_time' => tr('Look at the study time', 'Melihat waktu belajar'),
    'get_health' => tr('Look at the health log', 'Melihat kesehatan'),
    'get_achievements' => tr('Look at the achievements', 'Melihat pencapaian'),
    'get_statistics' => tr('Look at the statistics', 'Melihat statistik'),
    'list_routines' => tr('Look at the routines', 'Melihat rutinitas'),
    'search_memories' => tr('Search the memories', 'Mencari ingatan'),
    'list_calendar_events' || 'check_calendar_conflicts' => tr(
      'Look at the calendar',
      'Melihat kalender',
    ),
    'list_emails' ||
    'read_email' ||
    'summarize_emails' => tr('Read the email', 'Membaca email'),
    'search_drive_files' ||
    'read_drive_file' => tr('Read files in Drive', 'Membaca berkas di Drive'),
    'search_notion_pages' ||
    'read_notion_page' => tr('Read Notion', 'Membaca Notion'),
    _ => null,
  };
  if (known != null) {
    return known;
  }
  final action = actionName(tool);
  return action == _words(tool)
      ? tr('Work on it', 'Mengerjakan permintaan')
      : action;
}

/// How an action or a run ended.
String statusName(String status) => switch (status.toLowerCase()) {
  'success' ||
  'completed' ||
  'executed' ||
  'approved_and_executed' => tr('Done', 'Selesai'),
  'approved' => tr('Approved', 'Disetujui'),
  'rejected' => tr('Rejected', 'Ditolak'),
  'failed' => tr('Failed', 'Gagal'),
  'partial' => tr('Partly done', 'Sebagian selesai'),
  'undone' => tr('Undone', 'Dibatalkan'),
  'skipped' => tr('Skipped', 'Dilewati'),
  'pending' || 'proposed' => tr('Waiting', 'Menunggu'),
  'connected' => tr('Connected', 'Terhubung'),
  'disconnected' => tr('Disconnected', 'Diputus'),
  'logged_out' => tr('Signed out', 'Keluar'),
  _ => _words(status),
};
