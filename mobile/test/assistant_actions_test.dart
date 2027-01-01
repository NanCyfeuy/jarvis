import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/action_labels.dart';
import 'package:jarvis_mobile/core/utils/action_titles.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

/// What the cards say about the actions of the assistant.
const _said = <(String, Map<String, dynamic>, String, String?)>[
  (
    'update_task',
    {
      'task_id': 't1',
      'task_title': 'Baca',
      'parent_task_id': 'm1',
      'parent_title': 'Projek',
      'title': 'Baca bab I',
      'status': 'in_progress',
      'due_at': null,
    },
    'Ubah tugas “Baca”',
    'Langkah dari “Projek”\nJudul: Baca bab I\nTanpa tenggat\nDikerjakan',
  ),
  (
    'update_task',
    {'task_id': 't1', 'task_title': 'Baca', 'parent_task_id': ''},
    'Ubah tugas “Baca”',
    'Bukan langkah lagi',
  ),
  (
    'record_workout',
    {
      'workout_name': 'Push day',
      'day': '2020-03-02',
      'exercises': [
        {'name': 'Push-up', 'sets': 3, 'amount': 12, 'unit': 'reps'},
        {
          'name': 'Lari',
          'sets': 1,
          'amount': 1800,
          'unit': 'seconds',
          'note': '5 km',
        },
      ],
      'note': 'Berat',
    },
    'Latihan: Push day',
    '2 Mar 2020\nPush-up 3 × 12\nLari 1 × 30 menit, 5 km\nBerat',
  ),
  (
    'create_workout',
    {
      'name': 'Kaki',
      'weekdays': [1, 4],
      'remind_time': '17:30',
      'exercises': [
        {
          'name': 'Squat',
          'unit': 'reps',
          'target': {'sets': 4, 'min': 8, 'max': 10},
        },
        {'name': 'Lunge', 'unit': 'reps'},
      ],
    },
    'Latihan baru “Kaki”',
    'Sen, Kam, pengingat 17.30\nSquat 4 × 8–10\nLunge',
  ),
  (
    'update_workout',
    {
      'workout_name': 'Kaki',
      'name': 'Kaki A',
      'before': {'name': 'Kaki'},
      'exercises': [
        {'name': 'Plank', 'is_added': true},
      ],
      'removed_exercises': [
        {'name': 'Lunge'},
      ],
    },
    'Ubah latihan “Kaki”',
    'Nama: Kaki → Kaki A\nBaru: Plank\nDikeluarkan: Lunge',
  ),
  (
    'delete_workout',
    {'workout_name': 'Kaki', 'exercise_count': 4, 'training_count': 9},
    'Hapus latihan “Kaki”',
    'Rencana dengan 4 gerakan ikut hilang.\n'
        '9 catatan latihannya tetap ada di riwayat.',
  ),
  (
    'create_habit',
    {
      'name': 'Baca',
      'weekdays': [1, 2, 3, 4, 5, 6, 7],
      'remind_time': null,
    },
    'Kebiasaan baru “Baca”',
    'Setiap hari\nAsisten bisa melihat ini.',
  ),
  (
    'update_habit',
    {
      'habit_name': 'Baca',
      'weekdays': [1],
      'remind_time': null,
      'before': {
        'weekdays': [1, 2, 3, 4, 5, 6, 7],
        'remind_time': '20:00',
      },
    },
    'Ubah kebiasaan “Baca”',
    'Hari: Setiap hari → Senin\nPengingat: 20.00 → tidak ada',
  ),
  (
    'delete_habit',
    {'habit_name': 'Baca', 'done_days': 12},
    'Hapus kebiasaan “Baca”',
    'Riwayat 12 harinya ikut hilang.',
  ),
  (
    'add_classes',
    {
      'semester': 'Ganjil',
      'classes': [
        {
          'course': 'Basis Data',
          'weekdays': [1, 3],
          'start_time': '08:00',
          'end_time': '09:40',
          'place': 'Lab 2',
        },
        {
          'course': 'Fisika',
          'weekdays': [2],
          'start_time': '10:00',
          'end_time': '11:00',
          'remind_minutes': 30,
        },
      ],
    },
    'Tambah 2 kuliah, Ganjil',
    'Basis Data: Sen, Rab 08.00–09.40, Lab 2\n'
        'Fisika: Selasa 10.00–11.00, pengingat: 30 menit sebelumnya',
  ),
  (
    'update_class',
    {
      'class_course': 'Fisika',
      'weekday': 5,
      'remind_minutes': null,
      'follows_semester': false,
      'before': {'weekday': 2, 'remind_minutes': 15, 'follows_semester': true},
    },
    'Ubah kuliah “Fisika”',
    'Hari: Selasa → Jumat\nPengingat: 15 menit sebelumnya → Tidak ada',
  ),
  (
    'delete_class',
    {
      'class_course': 'Fisika',
      'class_weekday': 2,
      'class_start': '10:00',
      'class_end': '11:00',
    },
    'Hapus kuliah “Fisika”',
    'Selasa 10.00–11.00\nPengingatnya ikut hilang.',
  ),
  (
    'update_transaction',
    {
      'transaction_name': 'Makan siang',
      'currency': 'IDR',
      'amount': 25000,
      'category': 'transport',
      'wallet_id': 'b',
      'wallet_name': 'Tunai',
      'before': {
        'amount': 20000,
        'category': 'food',
        'wallet_id': 'a',
        'wallet_name': 'BCA',
      },
    },
    'Ubah “Makan siang”',
    'Jumlah: Rp20.000 → Rp25.000\n'
        'Kategori: Makan → Transportasi\n'
        'Dompet: BCA → Tunai',
  ),
  (
    'control_focus',
    {'action': 'pause', 'kind': 'focus', 'focus_title': 'Laporan'},
    'Jeda fokus',
    'Laporan',
  ),
  (
    'save_memory',
    {'content': 'Alergi kacang', 'category': 'persistent'},
    'Simpan ke Ingatan',
    'Alergi kacang',
  ),
  (
    'update_reminder',
    {
      'reminder_title': 'Kos',
      'title': 'Bayar kos',
      'recurrence_rule': null,
      'status': 'scheduled',
      'before': {
        'title': 'Kos',
        'recurrence_rule': 'FREQ=DAILY',
        'status': 'completed',
      },
    },
    'Ubah pengingat “Kos”',
    'Teks: Kos → Bayar kos\nPengulangan: Setiap hari → tidak ada',
  ),
  (
    'add_events',
    {
      'events': [
        {
          'title': 'Rapat',
          'day': '2020-05-04',
          'end_day': '2020-05-04',
          'start_time': '14:00',
          'end_time': '15:00',
          'place': 'Aula',
          'remind_minutes': 1440,
          'repeat': 'weekly',
          'repeat_every': 2,
          'repeat_until': '2020-07-04',
        },
      ],
    },
    'Kegiatan “Rapat”',
    '4 Mei 2020, 14.00–15.00, tiap 2 minggu, sampai 4 Jul 2020, Aula, '
        'pengingat: Sehari sebelumnya',
  ),
  (
    'add_events',
    {
      'events': [
        {'title': 'Kemah', 'day': '2020-05-04', 'end_day': '2020-05-06'},
        {'title': 'Futsal', 'day': '2020-05-07'},
      ],
    },
    'Tambah 2 kegiatan',
    'Kemah: 4 Mei 2020–6 Mei 2020, seharian\n'
        'Futsal: 7 Mei 2020, seharian',
  ),
  (
    'update_event',
    {
      'event_title': 'Rapat',
      'event_repeat': 'weekly',
      'event_repeat_every': 1,
      'day': '2020-05-05',
      'start_time': '16:00',
      'repeat_every': 2,
      'before': {
        'day': '2020-05-04',
        'start_time': null,
        'repeat_every': 1,
      },
    },
    'Ubah kegiatan “Rapat”',
    'Pengulangan: tiap minggu → tiap 2 minggu\n'
        'Tanggal: 4 Mei 2020 → 5 Mei 2020\n'
        'Mulai: seharian → 16.00',
  ),
  (
    'delete_event',
    {
      'event_title': 'Rapat',
      'event_day': '2020-05-04',
      'event_start': '14:00',
      'event_end': '15:00',
      'event_repeat': 'monthly',
      'event_repeat_every': 12,
    },
    'Hapus kegiatan “Rapat”',
    '4 Mei 2020, 14.00–15.00, tiap tahun\n'
        'Semua pengulangannya ikut hilang.\n'
        'Pengingatnya ikut hilang.',
  ),
  (
    'update_debt',
    {
      'debt_person': 'Dina',
      'currency': 'IDR',
      'amount': 60000,
      'promised_on': '2020-05-04',
      'before': {'amount': 50000, 'promised_on': null},
    },
    'Ubah utang Dina',
    'Jumlah: Rp50.000 → Rp60.000\nJanji kembali: tidak ada → 4 Mei 2020',
  ),
  (
    'update_subscription',
    {
      'subscription_name': 'Netflix',
      'currency': 'IDR',
      'frequency': 'yearly',
      'remind_days': null,
      'before': {'frequency': 'monthly', 'remind_days': 1},
    },
    'Ubah langganan “Netflix”',
    'Periode: tiap bulan → tiap tahun\n'
        'Pengingat: 1 hari sebelumnya → Mati',
  ),
  (
    'delete_subscription',
    {'subscription_name': 'Netflix', 'payment_count': 3},
    'Hapus langganan “Netflix”',
    'Jadwal dan pengingatnya ikut hilang.\n'
        '3 pembayaran yang tercatat tetap ada di dompet.',
  ),
  (
    'update_card',
    {
      'card_question': 'Apa itu sel?',
      'answer': 'Unit hidup',
      'before': {'answer': 'Unit'},
    },
    'Ubah kartu hafalan',
    'Apa itu sel?\nJawaban: Unit → Unit hidup',
  ),
  (
    'delete_card',
    {'card_question': 'Apa itu sel?', 'card_answer': 'Unit'},
    'Hapus kartu hafalan',
    'Apa itu sel?\n→ Unit',
  ),
  (
    'update_card_deck',
    {
      'deck_name': 'Bio',
      'name': 'Biologi',
      'before': {'name': 'Bio'},
    },
    'Ubah dek “Bio”',
    'Nama: Bio → Biologi',
  ),
  (
    'delete_card_deck',
    {'deck_name': 'Bio', 'card_count': 40},
    'Hapus dek “Bio”',
    '40 kartunya dan kemajuan belajarnya ikut hilang.',
  ),
  (
    'set_grade_target',
    {
      'average': 3.5,
      'before': {'average': null},
    },
    'Target IPK 3,5',
    'Target IPK: tidak ada → 3,5',
  ),
  (
    'delete_grade',
    {'grade_course': 'Fisika', 'grade_letter': 'A', 'component_count': 2},
    'Hapus nilai Fisika',
    'A\n2 komponen nilainya ikut hilang.\nIPK dihitung tanpa ini.',
  ),
  (
    'delete_journal',
    {'day': '2020-05-04', 'is_final': true},
    'Hapus jurnal 4 Mei 2020',
    'Suasana hati dan tulisan hari itu hilang.',
  ),
  (
    'delete_sleep',
    {'day': '2020-05-04', 'start': '23:00', 'end': '06:00'},
    'Hapus catatan tidur 4 Mei 2020',
    '23.00–06.00',
  ),
  (
    'delete_weight',
    {'day': '2020-05-04', 'kg': 64.5},
    'Hapus catatan berat 4 Mei 2020',
    '64,5 kg',
  ),
];

void main() {
  setUp(() => appLanguage.value = AppLanguage.id);
  tearDown(() => appLanguage.value = AppLanguage.en);

  test('a new reminder says when it rings', () {
    final detail = doneActionDetail('create_reminder', const {
      'title': 'Kos',
      'remind_at': '2020-05-04T09:05:00',
    });
    expect(detail, allOf(contains('4 Mei 2020'), endsWith('09.05')));
    expect(doneActionDetail('create_reminder', const {}), isNull);
  });

  test('a tool has a name in the language of the user', () {
    expect(toolName('create_reminder'), 'Membuat pengingat');
    expect(toolName('list_tasks'), 'Melihat tugas');
    expect(toolName('something_new'), 'Mengerjakan permintaan');
  });

  test('every action says what it does, and exactly with what', () {
    for (final (action, payload, title, detail) in _said) {
      expect(featureActionTitle(action, payload), title, reason: action);
      expect(featureActionDetail(action, payload), detail, reason: action);
      expect(showsWholeAction(action), isTrue, reason: action);
    }
    // A payload with nothing in it breaks no card.
    for (final (action, _, _, _) in _said) {
      featureActionTitle(action, const {});
      featureActionDetail(action, const {});
    }
  });

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: JarvisTheme.dark(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );

  test('a card says what becomes of the steps of a task', () {
    String? said(Map<String, dynamic> more) => featureActionDetail(
      'delete_task',
      {'task_title': 'Skripsi', 'step_count': 5, ...more},
    );
    expect(said({'with_steps': true}), 'Beserta 5 langkahnya');
    expect(
      said({'with_steps': false, 'reason': 'Selesai'}),
      '5 langkahnya tetap ada sebagai tugas\nAlasan: Selesai',
    );
    expect(
      featureActionDetail('delete_task', const {'task_title': 'Baca'}),
      isNull,
    );
  });

  test('a card names what goes', () {
    for (final (action, payload, title) in const [
      ('delete_task', {'task_title': 'Baca'}, 'Hapus tugas “Baca”'),
      ('delete_reminder', {'reminder_title': 'Rapat'}, 'Hapus pengingat “Rapat”'),
      ('delete_memory', {'memory_text': 'Suka kopi'}, 'Lupakan “Suka kopi”'),
      (
        'delete_transaction',
        {'transaction_name': 'Makan'},
        'Hapus transaksi “Makan”',
      ),
      // As stored by an older version.
      ('delete_task', {'task_id': 't1'}, 'Menghapus tugas'),
    ]) {
      expect(actionTitle(action, payload), title, reason: action);
    }
  });

  testWidgets('a breakdown says which steps exist already', (tester) async {
    await show(
      tester,
      ApprovalActionCard(
        proposalId: 'p',
        actionType: 'propose_task_breakdown',
        title: 'Projek',
        payload: const {
          'project_title': 'Projek',
          'tasks': [
            {'title': 'Baca', 'task_id': 't1'},
            {'title': 'Tulis'},
          ],
        },
        status: 'pending',
        onApprove: () async {},
        onEditApprove: (_) async {},
        onReject: () async {},
      ),
    );
    expect(find.text('2 langkah'), findsOneWidget);
    expect(find.text('1. Baca (sudah ada)'), findsOneWidget);
    expect(find.text('2. Tulis'), findsOneWidget);
  });

  testWidgets('a card shows every line of a timetable', (tester) async {
    final payload = {
      'classes': [
        for (var i = 1; i <= 12; i++)
          {
            'course': 'Kuliah $i',
            'weekdays': [1],
            'start_time': '08:00',
            'end_time': '09:00',
          },
      ],
    };
    await show(
      tester,
      ApprovalActionCard(
        proposalId: 'p',
        actionType: 'add_classes',
        title: 'x',
        payload: payload,
        status: 'pending',
        onApprove: () async {},
        onEditApprove: (_) async {},
        onReject: () async {},
      ),
    );
    final text = tester.widget<Text>(find.textContaining('Kuliah 12: '));
    expect(text.maxLines, isNull);
  });

  testWidgets('a card that deletes has nothing to correct', (tester) async {
    await show(
      tester,
      ApprovalActionCard(
        proposalId: 'p',
        actionType: 'delete_habit',
        title: 'Hapus kebiasaan “Baca”',
        payload: const {'habit_id': 'h', 'habit_name': 'Baca', 'done_days': 3},
        status: 'pending',
        onApprove: () async {},
        onEditApprove: (_) async {},
        onReject: () async {},
      ),
    );
    expect(find.byKey(const Key('action_edit_p')), findsNothing);
    expect(find.byKey(const Key('action_approve_p')), findsOneWidget);
    expect(find.text('Riwayat 3 harinya ikut hilang.'), findsOneWidget);
  });

  testWidgets('a card says when nothing can bring it back', (tester) async {
    for (final isFinal in [true, false]) {
      await show(
        tester,
        ApprovalActionCard(
          proposalId: 'p',
          actionType: 'delete_card_deck',
          title: 'Hapus dek “Bio”',
          payload: {'card_count': 900, 'is_final': isFinal},
          status: 'pending',
          onApprove: () async {},
          onEditApprove: (_) async {},
          onReject: () async {},
        ),
      );
      expect(
        find.text('Tidak bisa dikembalikan'),
        isFinal ? findsOneWidget : findsNothing,
      );
    }
  });

  test('the strip tells what was done at once', () {
    final (action, payload, _, detail) = _said.first;
    expect(doneActionDetail(action, payload), detail);
    expect(doneActionDetail('delete_habit', const {'done_days': 1}), isNull);
    expect(doneActionDetail('write_journal', const {'text': 'x'}), isNull);
  });
}
