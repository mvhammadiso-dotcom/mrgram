import 'api.dart';

/// mrgram havolalari: https://mrgram.onrender.com/@username va /p/123
/// (QR kod, ulashilgan havola) → ilova ichidagi ekran: `user:nom` yoki `post:id`
String? linkPayload(Uri u) {
  final s = u.pathSegments.where((e) => e.isNotEmpty).toList();
  if (s.isEmpty) return null;
  final first = Uri.decodeComponent(s[0]);
  if (first.startsWith('@') && first.length > 1) return 'user:${first.substring(1).toLowerCase()}';
  if (first == 'u' && s.length > 1) return 'user:${s[1].toLowerCase()}';
  if (first == 'p' && s.length > 1 && int.tryParse(s[1]) != null) return 'post:${s[1]}';
  return null;
}

String profileLink(String username) => '${Api.instance.baseUrl}/@$username';
String postLink(int id) => '${Api.instance.baseUrl}/p/$id';
