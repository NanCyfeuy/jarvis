/// What the user said about an action that waits for approval.
enum SpokenDecision {
  approve,
  reject,

  /// Nothing is done then.
  unclear,
}

const _consent = {
  'setuju', 'setujui', 'disetujui', 'approve', 'approved', 'agree', 'agreed', //
};
const _yes = {
  'ya', 'iya', 'iyah', 'yah', 'yes', 'yep', 'yeah', 'ok', 'oke', 'okay', //
  'okey', 'boleh', 'lanjut', 'lanjutkan', 'silakan', 'silahkan', 'sip', //
  'sure', 'betul', 'benar',
};
const _no = {
  'tidak', 'tak', 'nggak', 'ngga', 'enggak', 'engga', 'gak', 'ga', 'kagak', //
  'jangan', 'bukan', 'no', 'nope', 'not', 'dont', 'never', 'belum',
};
const _refusal = {
  'tolak', 'ditolak', 'batal', 'batalkan', 'batalin', 'reject', 'cancel', //
  'stop',
};

/// They say which action is meant, so they make a plain yes clear enough for
/// one that cannot be taken back.
const _deeds = {
  'hapus', 'hapuskan', 'hapusin', 'delete', 'remove', 'kirim', 'kirimkan', //
  'kirimin', 'send',
};
const _fillers = {
  'semua', 'semuanya', 'saja', 'aja', 'dong', 'deh', 'lah', 'kok', 'tolong', //
  'jarvis', 'itu', 'ini', 'please', 'all', 'it', 'them', 'that', 'this', //
  'do', 'i', 'saya', 'aku', 'mas', 'mbak', 'emailnya', 'email', 'tugasnya',
};

/// Reads [words] as an answer to whether something may be done. Only an answer
/// that is nothing else counts: `yes, but at three` is unclear. A [isStrict]
/// question, such as about a deletion, needs `approve` or `yes, delete`.
SpokenDecision readDecision(String words, {required bool isStrict}) {
  final said = words
      .toLowerCase()
      .replaceAll(RegExp("['’`]"), '')
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((word) => word.isNotEmpty)
      .toList();
  bool has(Set<String> kind) => said.any(kind.contains);
  final isKnown = said.every(
    (word) =>
        _consent.contains(word) ||
        _yes.contains(word) ||
        _no.contains(word) ||
        _refusal.contains(word) ||
        _deeds.contains(word) ||
        _fillers.contains(word),
  );
  if (!isKnown) {
    return SpokenDecision.unclear;
  }
  final agrees = has(_consent) || has(_yes);
  if (has(_no)) {
    // `Do not cancel` could mean either.
    return has(_refusal) ? SpokenDecision.unclear : SpokenDecision.reject;
  }
  if (has(_refusal)) {
    // Such as the end of the question itself.
    return agrees ? SpokenDecision.unclear : SpokenDecision.reject;
  }
  if (!agrees) {
    return SpokenDecision.unclear;
  }
  return !isStrict || has(_consent) || has(_deeds)
      ? SpokenDecision.approve
      : SpokenDecision.unclear;
}
