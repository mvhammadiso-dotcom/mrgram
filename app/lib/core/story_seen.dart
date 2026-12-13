import 'package:flutter/foundation.dart';

import 'models.dart';

/// Ko'rilgan story'lar (ilova ochiq turgan vaqt uchun): foydalanuvchi → ko'rilgan eng katta story raqami.
/// Story ko'rilishi bilan o'sha odamning hamma joydagi (izoh, reels, chat, ro'yxatlar) rangli halqasi
/// darhol kulrangga o'tadi — story muddati tugashini kutmasdan.
class StorySeen {
  StorySeen._();
  static final version = ValueNotifier<int>(0);
  static final _max = <int, int>{};

  static void mark(int userId, int storyId) {
    if (userId <= 0 || (_max[userId] ?? 0) >= storyId) return;
    _max[userId] = storyId;
    version.value++;
  }

  /// Hisobdan chiqqanda tozalanadi (boshqa akkaunt boshqa story'larni ko'rgan)
  static void clear() {
    _max.clear();
    version.value++;
  }

  /// none | seen | unseen — serverdan kelgan holat + shu yerda ko'rilganlar
  static String ring(User u, [String? given]) {
    final r = given ?? u.story;
    if (r != 'unseen') return r;
    final seen = _max[u.id] ?? 0;
    return u.storyMax > 0 && seen >= u.storyMax ? 'seen' : r;
  }
}
