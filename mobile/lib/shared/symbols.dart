import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/l10n.dart';
import '../core/theme.dart';

String hueName(AppHue hue) => switch (hue) {
  JarvisHue.orange => tr('Orange', 'Oranye'),
  JarvisHue.blue => tr('Blue', 'Biru'),
  JarvisHue.cyan => tr('Cyan', 'Biru toska'),
  JarvisHue.violet => tr('Violet', 'Ungu'),
  JarvisHue.green => tr('Green', 'Hijau'),
  JarvisHue.grey => tr('Grey', 'Abu-abu'),
  JarvisHue.red => tr('Red', 'Merah'),
  ExtraHue.pink => tr('Pink', 'Merah muda'),
  ExtraHue.yellow => tr('Yellow', 'Kuning'),
  ExtraHue.lime => tr('Lime', 'Hijau limau'),
  ExtraHue.teal => tr('Teal', 'Hijau toska'),
  ExtraHue.indigo => tr('Indigo', 'Nila'),
  ExtraHue.brown => tr('Brown', 'Cokelat'),
  _ => tr('Your own', 'Pilih sendiri'),
};

/// The parts of the catalogue, in the order the picker shows them.
enum SymbolGroup {
  body('Body and sport', 'Tubuh dan olahraga'),
  mind('Mind and study', 'Pikiran dan belajar'),
  food('Food and drink', 'Makan dan minum'),
  home('Home', 'Rumah'),
  money('Money and work', 'Uang dan kerja'),
  travel('Travel', 'Perjalanan'),
  fun('Free time', 'Waktu luang'),
  nature('Nature', 'Alam'),
  faith('Faith', 'Ibadah'),
  signs('Signs', 'Tanda');

  const SymbolGroup(this.en, this.id);

  final String en;
  final String id;

  String get title => tr(en, id);
}

typedef AppSymbol = ({
  IconData icon,
  JarvisHue hue,
  SymbolGroup group,
  String en,
  String id,
  // Other words by which the search finds it, in both languages.
  String words,
});

AppSymbol _s(
  IconData icon,
  JarvisHue hue,
  SymbolGroup group,
  String en,
  String id, [
  String words = '',
]) => (icon: icon, hue: hue, group: group, en: en, id: id, words: words);

/// Every symbol that can be chosen, by the name that is stored. The server
/// lists the same names for the assistant.
final Map<String, AppSymbol> symbols = _catalogue();

Map<String, AppSymbol> _catalogue() {
  const body = SymbolGroup.body;
  const mind = SymbolGroup.mind;
  const food = SymbolGroup.food;
  const home = SymbolGroup.home;
  const money = SymbolGroup.money;
  const travel = SymbolGroup.travel;
  const fun = SymbolGroup.fun;
  const nature = SymbolGroup.nature;
  const faith = SymbolGroup.faith;
  const signs = SymbolGroup.signs;
  const orange = JarvisHue.orange;
  const blue = JarvisHue.blue;
  const cyan = JarvisHue.cyan;
  const violet = JarvisHue.violet;
  const green = JarvisHue.green;
  const grey = JarvisHue.grey;
  const red = JarvisHue.red;
  return {
    'run': _s(LucideIcons.footprints, orange, body, 'Running', 'Lari', 'walk steps jalan kaki langkah jogging'),
    'gym': _s(LucideIcons.dumbbell, violet, body, 'Training', 'Latihan', 'workout fitness olahraga beban'),
    'bike': _s(LucideIcons.bike, green, body, 'Bicycle', 'Sepeda', 'cycling bersepeda gowes'),
    'swim': _s(LucideIcons.waves, cyan, body, 'Swimming', 'Renang', 'pool berenang kolam'),
    'heart': _s(LucideIcons.heart, red, body, 'Heart', 'Jantung hati', 'love cinta kardio cardio'),
    'health': _s(LucideIcons.heartPulse, red, body, 'Health', 'Kesehatan', 'medical dokter berobat'),
    'pill': _s(LucideIcons.pill, green, body, 'Medicine', 'Obat', 'pill vitamin pil'),
    'apple': _s(LucideIcons.apple, red, body, 'Healthy food', 'Makanan sehat', 'apple fruit diet apel buah'),
    'no_smoking': _s(LucideIcons.cigaretteOff, red, body, 'No smoking', 'Tanpa rokok', 'cigarette merokok berhenti'),
    'tooth': _s(LucideIcons.toothbrush, cyan, body, 'Teeth', 'Gigi', 'toothbrush sikat gigi dentist'),
    'shower': _s(LucideIcons.showerHead, blue, body, 'Shower', 'Mandi', 'bath wash'),
    'sleep': _s(LucideIcons.moon, violet, body, 'Sleep', 'Tidur', 'night malam bed'),
    'book': _s(LucideIcons.bookOpen, blue, mind, 'Reading', 'Membaca', 'book buku baca'),
    'notes': _s(LucideIcons.notebookPen, green, mind, 'Notes', 'Catatan', 'journal write menulis jurnal'),
    'language': _s(LucideIcons.languages, cyan, mind, 'Language', 'Bahasa', 'english inggris vocabulary'),
    'education': _s(LucideIcons.graduationCap, blue, mind, 'Study', 'Belajar', 'education school college pendidikan kuliah sekolah'),
    'brain': _s(LucideIcons.brain, violet, mind, 'Mind', 'Pikiran', 'brain meditation otak meditasi'),
    'code': _s(LucideIcons.code, grey, mind, 'Coding', 'Ngoding', 'program computer komputer'),
    'idea': _s(LucideIcons.lightbulb, orange, mind, 'Idea', 'Ide', 'light lamp lampu gagasan'),
    'phone_off': _s(LucideIcons.phoneOff, grey, mind, 'Phone off', 'Tanpa ponsel', 'hp gadget screen layar'),
    'restaurant': _s(LucideIcons.utensils, orange, food, 'Food', 'Makanan', 'eat meal restaurant makan restoran'),
    'coffee': _s(LucideIcons.coffee, orange, food, 'Coffee', 'Kopi', 'tea teh cafe kafe'),
    'water': _s(LucideIcons.droplet, cyan, food, 'Water', 'Air', 'drink minum'),
    'soft_drink': _s(LucideIcons.cupSoda, red, food, 'Drinks', 'Minuman', 'soda juice jus boba'),
    'salad': _s(LucideIcons.salad, green, food, 'Vegetables', 'Sayur', 'salad diet'),
    'snack': _s(LucideIcons.cookie, orange, food, 'Snacks', 'Camilan', 'cookie jajan kue'),
    'cooking': _s(LucideIcons.cookingPot, orange, food, 'Cooking', 'Memasak', 'kitchen dapur masak'),
    'home': _s(LucideIcons.house, blue, home, 'Home', 'Rumah', 'house rent kos sewa'),
    'cleaning': _s(LucideIcons.brushCleaning, cyan, home, 'Cleaning', 'Bersih-bersih', 'sweep broom sapu beres'),
    'laundry': _s(LucideIcons.washingMachine, blue, home, 'Laundry', 'Cuci baju', 'wash mencuci'),
    'clothes': _s(LucideIcons.shirt, violet, home, 'Clothes', 'Pakaian', 'shirt baju kaos'),
    'bed': _s(LucideIcons.bedDouble, violet, home, 'Bed', 'Kasur', 'room kamar'),
    'repair': _s(LucideIcons.wrench, grey, home, 'Repairs', 'Perbaikan', 'service servis bengkel'),
    'wifi': _s(LucideIcons.wifi, blue, home, 'Internet', 'Internet', 'wifi kuota data'),
    'electricity': _s(LucideIcons.zap, orange, home, 'Electricity', 'Listrik', 'lightning token pln'),
    'water_bill': _s(LucideIcons.droplets, blue, home, 'Water bill', 'Tagihan air', 'pdam'),
    'wallet': _s(LucideIcons.wallet, blue, money, 'Wallet', 'Dompet', 'money uang'),
    'cash': _s(LucideIcons.banknote, green, money, 'Cash', 'Tunai', 'money uang'),
    'salary': _s(LucideIcons.banknote, green, money, 'Salary', 'Gaji', 'income pemasukan'),
    'bank': _s(LucideIcons.landmark, blue, money, 'Bank', 'Bank', 'rekening account'),
    'card': _s(LucideIcons.creditCard, violet, money, 'Card', 'Kartu', 'credit debit kredit'),
    'phone': _s(LucideIcons.smartphone, cyan, money, 'Phone', 'Ponsel', 'e-wallet hp pulsa'),
    'savings': _s(LucideIcons.piggyBank, green, money, 'Savings', 'Tabungan', 'save menabung celengan'),
    'investment': _s(LucideIcons.trendingUp, green, money, 'Investment', 'Investasi', 'stock saham reksa dana'),
    'business': _s(LucideIcons.store, orange, money, 'Business', 'Usaha', 'shop store toko bisnis jualan'),
    'work': _s(LucideIcons.briefcase, grey, money, 'Work', 'Kerja', 'job office kantor'),
    'bills': _s(LucideIcons.receipt, red, money, 'Bills', 'Tagihan', 'invoice struk bayar'),
    'tax': _s(LucideIcons.receiptText, grey, money, 'Tax', 'Pajak', 'stnk pbb'),
    'shopping': _s(LucideIcons.shoppingBag, red, money, 'Shopping', 'Belanja', 'buy beli'),
    'cart': _s(LucideIcons.shoppingCart, orange, money, 'Groceries', 'Belanja bulanan', 'market pasar supermarket'),
    'transport': _s(LucideIcons.bus, blue, travel, 'Transport', 'Transportasi', 'bus angkot ojek'),
    'car': _s(LucideIcons.car, blue, travel, 'Car', 'Mobil', 'drive parkir'),
    'motorbike': _s(LucideIcons.motorbike, orange, travel, 'Motorbike', 'Motor', 'ride ojek'),
    'fuel': _s(LucideIcons.fuel, red, travel, 'Fuel', 'Bensin', 'gas bbm'),
    'train': _s(LucideIcons.trainFront, cyan, travel, 'Train', 'Kereta', 'krl mrt'),
    'travel': _s(LucideIcons.plane, cyan, travel, 'Travel', 'Liburan', 'plane flight pesawat perjalanan'),
    'ticket': _s(LucideIcons.ticket, violet, travel, 'Ticket', 'Tiket', 'event acara'),
    'entertainment': _s(LucideIcons.clapperboard, violet, fun, 'Movies', 'Film', 'entertainment cinema hiburan bioskop'),
    'subscriptions': _s(LucideIcons.tvMinimalPlay, red, fun, 'Subscriptions', 'Langganan', 'tv streaming'),
    'music': _s(LucideIcons.music, violet, fun, 'Music', 'Musik', 'song lagu nyanyi'),
    'guitar': _s(LucideIcons.guitar, orange, fun, 'Guitar', 'Gitar', 'instrument alat musik'),
    'camera': _s(LucideIcons.camera, cyan, fun, 'Photos', 'Foto', 'camera kamera'),
    'game': _s(LucideIcons.gamepad2, violet, fun, 'Games', 'Game', 'play main'),
    'art': _s(LucideIcons.palette, red, fun, 'Art', 'Seni', 'draw paint gambar lukis'),
    'gift': _s(LucideIcons.gift, red, fun, 'Gift', 'Hadiah', 'present kado'),
    'plant': _s(LucideIcons.sprout, green, nature, 'Plants', 'Tanaman', 'garden kebun siram'),
    'pets': _s(LucideIcons.pawPrint, orange, nature, 'Pets', 'Hewan', 'cat dog kucing anjing peliharaan'),
    'morning': _s(LucideIcons.sunrise, orange, nature, 'Morning', 'Pagi', 'sun matahari bangun'),
    'nature': _s(LucideIcons.treePine, green, nature, 'Nature', 'Alam', 'tree pohon hiking'),
    'baby': _s(LucideIcons.baby, cyan, nature, 'Baby', 'Bayi', 'child anak'),
    'pray': _s(LucideIcons.sparkles, blue, faith, 'Prayer', 'Ibadah', 'worship doa sholat'),
    'mosque': _s(LucideIcons.mosque, green, faith, 'Mosque', 'Masjid', 'pray sholat jumat mengaji'),
    'church': _s(LucideIcons.church, blue, faith, 'Church', 'Gereja', 'pray doa'),
    'charity': _s(LucideIcons.handHeart, red, faith, 'Charity', 'Sedekah', 'donation zakat infak donasi amal'),
    'check': _s(LucideIcons.check, grey, signs, 'Other', 'Lainnya', 'done selesai'),
    'category': _s(LucideIcons.shapes, grey, signs, 'Shapes', 'Bentuk', 'other lainnya'),
    'star': _s(LucideIcons.star, orange, signs, 'Star', 'Bintang', 'favorite favorit'),
    'flag': _s(LucideIcons.flag, red, signs, 'Flag', 'Bendera', 'goal target tujuan'),
    'scissors': _s(LucideIcons.scissors, grey, signs, 'Haircut', 'Potong rambut', 'scissors gunting salon'),
  };
}

/// Where a symbol is chosen.
enum SymbolKind {
  habit(
    ['run', 'book', 'water', 'sleep', 'gym', 'pray', 'health', 'check'],
    'check',
  ),
  wallet([
    'wallet',
    'cash',
    'bank',
    'card',
    'phone',
    'savings',
    'investment',
    'business',
  ], 'wallet'),
  category([
    'category',
    'restaurant',
    'transport',
    'bills',
    'shopping',
    'health',
    'pets',
    'home',
  ], 'category');

  const SymbolKind(this.suggestions, this.fallback);

  /// The names the form offers without opening the whole catalogue.
  final List<String> suggestions;

  /// The symbol of a name that is not known.
  final String fallback;
}

/// Stored names that are not in the catalogue themselves, among them those the
/// server gives its built-in categories.
const _aliases = {
  'food': 'restaurant',
  'directions_car': 'transport',
  'receipt_long': 'bills',
  'shopping_bag': 'shopping',
  'medical_services': 'health',
  'movie': 'entertainment',
  'payments': 'salary',
  'fitness': 'gym',
};

AppSymbol symbolOf(String name, SymbolKind kind) {
  // The health of a habit has always been its medicine.
  if (kind == SymbolKind.habit && name == 'health') {
    return _s(
      LucideIcons.pill,
      JarvisHue.green,
      SymbolGroup.body,
      'Health',
      'Kesehatan',
      'medicine pill obat vitamin',
    );
  }
  return symbols[_aliases[name] ?? name] ?? symbols[kind.fallback]!;
}

/// The names a picker of [kind] offers. Of two that look the same there, one is
/// left, a suggested one before others.
List<String> symbolNames(SymbolKind kind) {
  final seen = {for (final name in kind.suggestions) symbolOf(name, kind).icon};
  return [
    for (final name in symbols.keys)
      if (kind.suggestions.contains(name) ||
          seen.add(symbolOf(name, kind).icon))
        name,
  ];
}

/// Whether [query], in either language, is a word of [name] or of its group.
bool symbolMatches(String name, SymbolKind kind, String query) {
  final symbol = symbolOf(name, kind);
  final text = [
    name,
    symbol.en,
    symbol.id,
    symbol.words,
    symbol.group.en,
    symbol.group.id,
  ].join(' ').toLowerCase();
  return text.contains(query.trim().toLowerCase());
}
