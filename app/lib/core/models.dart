// Server javoblaridan olinadigan ma'lumot modellari
typedef Json = Map<String, dynamic>;

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('$v') ?? 0);
bool _b(dynamic v) => v == true || v == 1;
String _s(dynamic v) => v == null ? '' : '$v';
List<Json> _l(dynamic v) => v is List ? v.cast<Json>() : const [];

class User {
  User({
    required this.id,
    required this.username,
    this.name = '',
    this.avatar = '',
    this.verified = false,
    this.isPrivate = false,
    this.bio = '',
    this.website = '',
    this.postCount = 0,
    this.followerCount = 0,
    this.followingCount = 0,
    this.followStatus = 'none',
    this.followsYou = false,
    this.blocked = false,
    this.closeFriend = false,
    this.canSee = true,
    this.story = 'none',
    this.mutual = const [],
    this.email = '',
    this.phone = '',
    this.lang = '',
    this.online = false,
    this.lastSeen,
    this.showActivity = true,
    this.reason = '',
    this.mutedPosts = false,
    this.mutedStories = false,
    this.hiddenWords = const [],
    this.dmPolicy = 'everyone',
    this.groupPolicy = 'everyone',
    this.mentionPolicy = 'everyone',
    this.staff = false,
    this.storyMax = 0,
    this.note,
    this.collabStatus = '',
    this.createdAt = 0,
    this.nickname = '',
  });

  final int id;
  String username;

  /// eng oxirgi faol story raqami: shu (yoki undan kattasi) ko'rilgan bo'lsa halqa kulrang bo'ladi
  int storyMax;

  /// 24 soatlik zametka (profil avatari ustidagi pufak)
  Note? note;

  /// hamkorlar ro'yxatida: pending | accepted
  String collabStatus;
  String name;
  String avatar;
  bool verified;
  bool isPrivate;
  String bio;
  String website;
  int postCount;
  int followerCount;
  int followingCount;

  /// none | pending | accepted | self
  String followStatus;
  bool followsYou;
  bool blocked;
  bool closeFriend;
  bool canSee;

  /// none | seen | unseen
  String story;
  List<User> mutual;
  String email;
  String phone;
  String lang;
  bool online;

  /// Oxirgi marta onlayn bo'lgan vaqt (ms); faollik yashirilgan bo'lsa null
  int? lastSeen;

  /// O'z profili: faollik holatini boshqalarga ko'rsatish
  bool showActivity;
  String reason;

  /// Ovozsiz qilingan: postlari / story'lari lentada ko'rinmaydi
  bool mutedPosts;
  bool mutedStories;

  /// O'z profili: izohlarda yashiriladigan so'zlar
  List<String> hiddenWords;

  /// O'z profili: kim yoza oladi / guruhga qo'sha oladi / story'da belgilay oladi (following, followers, everyone)
  String dmPolicy;
  String groupPolicy;
  String mentionPolicy;

  /// Xodim (@mrgram): arizalar va shikoyatlarni ko'radi
  bool staff;

  /// Akkaunt ochilgan vaqt (ms)
  final int createdAt;

  /// Chatdagi taxallus (shu suhbat a'zolariga ko'rinadi)
  final String nickname;

  String get displayName => name.isNotEmpty ? name : username;

  /// Chatda ko'rsatiladigan ism: taxallus bo'lsa — u
  String get chatName => nickname.isNotEmpty ? nickname : displayName;

  factory User.fromJson(Json j) => User(
    id: _i(j['id']),
    username: _s(j['username']),
    name: _s(j['name']),
    avatar: _s(j['avatar']),
    verified: _b(j['verified']),
    isPrivate: _b(j['isPrivate']),
    bio: _s(j['bio']),
    website: _s(j['website']),
    postCount: _i(j['postCount']),
    followerCount: _i(j['followerCount']),
    followingCount: _i(j['followingCount']),
    followStatus: j['followStatus'] == null ? 'none' : _s(j['followStatus']),
    followsYou: _b(j['followsYou']),
    blocked: _b(j['blocked']),
    closeFriend: _b(j['closeFriend']),
    canSee: j['canSee'] == null ? true : _b(j['canSee']),
    story: j['story'] == null ? 'none' : _s(j['story']),
    mutual: _l(j['mutual']).map(User.fromJson).toList(),
    email: _s(j['email']),
    phone: _s(j['phone']),
    lang: _s(j['lang']),
    online: _b(j['online']),
    lastSeen: j['lastSeen'] == null ? null : _i(j['lastSeen']),
    showActivity: j['showActivity'] == null ? true : _b(j['showActivity']),
    reason: _s(j['reason']),
    mutedPosts: _b(j['mutedPosts']),
    mutedStories: _b(j['mutedStories']),
    hiddenWords: j['hiddenWords'] is List ? (j['hiddenWords'] as List).map((e) => '$e').toList() : const [],
    dmPolicy: j['dmPolicy'] == null ? 'everyone' : _s(j['dmPolicy']),
    groupPolicy: j['groupPolicy'] == null ? 'everyone' : _s(j['groupPolicy']),
    mentionPolicy: j['mentionPolicy'] == null ? 'everyone' : _s(j['mentionPolicy']),
    staff: _b(j['staff']),
    storyMax: _i(j['storyMax']),
    note: j['note'] is Map ? Note.fromJson((j['note'] as Map).cast<String, dynamic>()) : null,
    collabStatus: _s(j['status']),
    createdAt: _i(j['createdAt']),
    nickname: _s(j['nickname']),
  );
}

/// 24 soatlik zametka: qisqa matn, pufak rangi, emoji, GIF va joylashuv
class Note {
  Note({
    required this.user,
    this.text = '',
    this.color = '',
    this.emoji = '',
    this.gifUrl = '',
    this.gifW = 0,
    this.gifH = 0,
    this.location = '',
    this.liked = false,
    this.audience = 'mutual',
    this.likeCount = 0,
    this.createdAt = 0,
    this.expiresAt = 0,
  });
  final User user;
  final String text;

  /// #RRGGBB yoki bo'sh (oddiy shisha pufak)
  final String color;
  final String emoji;
  final String gifUrl;
  final int gifW, gifH;
  final String location;
  bool liked;
  final String audience;
  int likeCount;
  final int createdAt;
  final int expiresAt;
  factory Note.fromJson(Json j) {
    final g = j['gif'] is Map ? (j['gif'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    return Note(
      user: j['user'] is Map ? User.fromJson((j['user'] as Map).cast<String, dynamic>()) : User(id: 0, username: ''),
      text: _s(j['text']),
      color: _s(j['color']),
      emoji: _s(j['emoji']),
      gifUrl: _s(g['url']),
      gifW: _i(g['w']),
      gifH: _i(g['h']),
      location: _s(j['location']),
      liked: _b(j['liked']),
      audience: j['audience'] == null ? 'mutual' : _s(j['audience']),
      likeCount: _i(j['likeCount']),
      createdAt: _i(j['createdAt']),
      expiresAt: _i(j['expiresAt']),
    );
  }
}

class MediaItem {
  MediaItem({required this.url, this.kind = 'image', this.w = 0, this.h = 0, this.thumb = ''});
  final String url;

  /// Video muqovasi (rasm). Bo'sh bo'lsa — to'rlarda oddiy qora fon ko'rsatiladi
  final String thumb;
  final String kind;
  final int w;
  final int h;
  bool get isVideo => kind == 'video';

  /// Asl format saqlanadi: tik (9:16) dan keng (1.91:1) gacha kesilmasdan ko'rsatiladi
  double get aspect => (w > 0 && h > 0) ? (w / h).clamp(0.5625, 1.91) : 1.0;
  factory MediaItem.fromJson(Json j) =>
      MediaItem(url: _s(j['url']), kind: _s(j['kind']).isEmpty ? 'image' : _s(j['kind']), w: _i(j['w']), h: _i(j['h']), thumb: _s(j['thumb']));
}

class Post {
  Post({
    required this.id,
    required this.type,
    required this.user,
    required this.caption,
    required this.location,
    required this.media,
    required this.likeCount,
    required this.commentCount,
    this.viewCount = 0,
    this.shareCount = 0,
    required this.liked,
    required this.saved,
    required this.likedBy,
    required this.tagged,
    required this.commentsOff,
    required this.likesHidden,
    required this.archived,
    required this.pinned,
    required this.createdAt,
    this.repostCount = 0,
    this.feedTs = 0,
    this.suggested = false,
    this.reposted = false,
    this.repostedBy = const [],
    this.collabs = const [],
  });

  final int id;
  final String type;
  final User user;

  /// repostlar soni, men repost qilganmanmi, obuna bo'lganlarimdan kimlar repost qilgan
  int repostCount;

  /// Lentadagi o'rni: post vaqti yoki obuna bo'lganim repost qilgan vaqt (sahifalash uchun)
  final int feedTs;

  /// Lentadagi tavsiya video (obuna bo'linmagan akkauntdan)
  final bool suggested;
  bool reposted;
  List<User> repostedBy;

  /// hamkor mualliflar (tasdiqlaganlar; muallifga — kutilayotganlar ham)
  List<User> collabs;
  List<User> get acceptedCollabs => collabs.where((u) => u.collabStatus != 'pending').toList();
  String caption;
  String location;
  final List<MediaItem> media;
  int? likeCount;
  int commentCount;

  /// ko'rishlar soni (videolar to'rida ▶ 1.1k)
  int viewCount;

  /// chatlarga yuborilgan / story'ga ulashilgan marta
  int shareCount;
  bool liked;
  bool saved;
  final User? likedBy;
  final List<User> tagged;
  bool commentsOff;
  bool likesHidden;
  bool archived;
  bool pinned;
  final int createdAt;

  bool get isReel => type == 'reel';

  bool get firstIsVideo => media.isNotEmpty && media.first.isVideo;

  factory Post.fromJson(Json j) => Post(
    id: _i(j['id']),
    type: _s(j['type']),
    user: User.fromJson(j['user'] as Json),
    caption: _s(j['caption']),
    location: _s(j['location']),
    media: _l(j['media']).map(MediaItem.fromJson).toList(),
    likeCount: j['likeCount'] == null ? null : _i(j['likeCount']),
    commentCount: _i(j['commentCount']),
    viewCount: _i(j['viewCount']),
    shareCount: _i(j['shareCount']),
    liked: _b(j['liked']),
    saved: _b(j['saved']),
    likedBy: j['likedBy'] == null ? null : User.fromJson(j['likedBy'] as Json),
    tagged: _l(j['tagged']).map(User.fromJson).toList(),
    commentsOff: _b(j['commentsOff']),
    likesHidden: _b(j['likesHidden']),
    archived: _b(j['archived']),
    pinned: _b(j['pinned']),
    createdAt: _i(j['createdAt']),
    repostCount: _i(j['repostCount']),
    feedTs: _i(j['feedTs']),
    suggested: _b(j['suggested']),
    reposted: _b(j['reposted']),
    repostedBy: _l(j['repostedBy']).map(User.fromJson).toList(),
    collabs: _l(j['collabs']).map(User.fromJson).toList(),
  );

  void apply(Post o) {
    repostCount = o.repostCount;
    reposted = o.reposted;
    repostedBy = o.repostedBy;
    collabs = o.collabs;
    likeCount = o.likeCount;
    commentCount = o.commentCount;
    viewCount = o.viewCount;
    shareCount = o.shareCount;
    liked = o.liked;
    saved = o.saved;
    caption = o.caption;
    location = o.location;
    commentsOff = o.commentsOff;
    likesHidden = o.likesHidden;
    archived = o.archived;
    pinned = o.pinned;
  }
}

class Comment {
  Comment({
    required this.id,
    required this.postId,
    required this.parentId,
    required this.user,
    required this.text,
    required this.likeCount,
    required this.liked,
    required this.replyCount,
    required this.createdAt,
    this.hidden = false,
    this.mediaUrl = '',
    this.mediaKind = '',
    this.mediaW = 0,
    this.mediaH = 0,
  });
  final int id;
  final int postId;

  /// izohdagi rasm yoki GIF ('image' | 'gif'; bo'sh — yo'q)
  final String mediaUrl, mediaKind;
  final int mediaW, mediaH;

  /// post egasining yashirin so'zlariga mos kelgan (faqat yozganning o'ziga ko'rinadi)
  final bool hidden;
  final int? parentId;
  final User user;
  final String text;
  int likeCount;
  bool liked;
  int replyCount;
  final int createdAt;
  factory Comment.fromJson(Json j) => Comment(
    id: _i(j['id']),
    postId: _i(j['postId']),
    parentId: j['parentId'] == null ? null : _i(j['parentId']),
    user: User.fromJson(j['user'] as Json),
    text: _s(j['text']),
    likeCount: _i(j['likeCount']),
    liked: _b(j['liked']),
    replyCount: _i(j['replyCount']),
    createdAt: _i(j['createdAt']),
    hidden: _b(j['hidden']),
    mediaUrl: j['media'] is Map ? _s(j['media']['url']) : '',
    mediaKind: j['media'] is Map ? _s(j['media']['kind']) : '',
    mediaW: j['media'] is Map ? _i(j['media']['w']) : 0,
    mediaH: j['media'] is Map ? _i(j['media']['h']) : 0,
  );
}

class Story {
  Story({
    required this.id,
    required this.url,
    required this.kind,
    required this.caption,
    required this.closeFriends,
    required this.seen,
    required this.liked,
    required this.createdAt,
    required this.expiresAt,
    this.viewCount,
    this.thumb = '',
    this.post,
    this.layers = const [],
    this.answerCount,
    this.origin,
    this.collabs = const [],
    this.mentionsMe = false,
  });
  final int id;
  final String url;

  /// boshqaning story'sidan qo'shilgan (belgilangan yoki hamkor): asl story va uning egasi
  final StoryOrigin? origin;

  /// hamkor mualliflar ("a va b")
  final List<User> collabs;

  /// shu story'da meni belgilashgan — "Story'ingizga qo'shish" tugmasi
  final bool mentionsMe;
  final String kind;
  final String thumb;

  /// Boshqa odamning reel/postini ulashgan story — bosilsa o'sha post ochiladi
  final StoryPost? post;
  final String caption;
  final bool closeFriends;
  bool seen;
  bool liked;
  final int createdAt;
  final int expiresAt;
  final int? viewCount;

  /// story muharriri qatlamlari (matn, chizma, stikerlar) — JSON ko'rinishida
  List<Json> layers;

  /// egasi uchun: savol stikeriga kelgan javoblar soni
  final int? answerCount;
  bool get isVideo => kind == 'video';
  factory Story.fromJson(Json j) => Story(
    id: _i(j['id']),
    url: _s(j['url']),
    kind: _s(j['kind']),
    caption: _s(j['caption']),
    closeFriends: _b(j['closeFriends']),
    seen: _b(j['seen']),
    liked: _b(j['liked']),
    createdAt: _i(j['createdAt']),
    expiresAt: _i(j['expiresAt']),
    viewCount: j['viewCount'] == null ? null : _i(j['viewCount']),
    layers: _l(j['layers']).map((e) => Map<String, dynamic>.of(e)).toList(),
    answerCount: j['answerCount'] == null ? null : _i(j['answerCount']),
    thumb: _s(j['thumb']),
    post: j['post'] is Map ? StoryPost.fromJson((j['post'] as Map).cast<String, dynamic>()) : null,
    origin: j['origin'] is Map ? StoryOrigin.fromJson((j['origin'] as Map).cast<String, dynamic>()) : null,
    collabs: _l(j['collabs']).map(User.fromJson).toList(),
    mentionsMe: _b(j['mentionsMe']),
  );
}

class StoryOrigin {
  StoryOrigin({required this.id, required this.kind, required this.user});
  final int id;

  /// mention | collab
  final String kind;
  final User? user;
  factory StoryOrigin.fromJson(Json j) =>
      StoryOrigin(id: _i(j['id']), kind: _s(j['kind']), user: j['user'] is Map ? User.fromJson((j['user'] as Map).cast<String, dynamic>()) : null);
}

class StoryPost {
  StoryPost({required this.id, required this.type, required this.user});
  final int id;
  final String type;
  final User user;
  bool get isReel => type == 'reel';
  factory StoryPost.fromJson(Json j) => StoryPost(id: _i(j['id']), type: _s(j['type']), user: User.fromJson((j['user'] as Map).cast<String, dynamic>()));
}

class StoryGroup {
  StoryGroup({required this.user, required this.stories, this.title, this.muted = false});
  final User user;
  final List<Story> stories;

  /// ovozsiz qilingan akkaunt — qator oxirida xira ko'rinadi
  final bool muted;

  /// highlight sarlavhasi (oddiy story'da null)
  final String? title;
  bool get allSeen => stories.every((s) => s.seen);
  bool get hasCloseFriends => stories.any((s) => s.closeFriends);
  factory StoryGroup.fromJson(Json j) =>
      StoryGroup(user: User.fromJson(j['user'] as Json), stories: _l(j['stories']).map(Story.fromJson).toList(), muted: _b(j['muted']));
}

class Highlight {
  Highlight({required this.id, required this.title, required this.cover, required this.stories});
  final int id;
  final String title;
  final String cover;
  final List<Story> stories;
  factory Highlight.fromJson(Json j) =>
      Highlight(id: _i(j['id']), title: _s(j['title']), cover: _s(j['cover']), stories: _l(j['stories']).map(Story.fromJson).toList());
}

class AppNotification {
  AppNotification({
    required this.id,
    required this.type,
    required this.actor,
    required this.postId,
    required this.text,
    required this.thumb,
    required this.read,
    required this.createdAt,
  });
  final int id;
  final String type;
  final User actor;
  final int? postId;
  final String text;
  final String? thumb;
  final bool read;
  final int createdAt;
  factory AppNotification.fromJson(Json j) => AppNotification(
    id: _i(j['id']),
    type: _s(j['type']),
    actor: User.fromJson(j['actor'] as Json),
    postId: j['postId'] == null ? null : _i(j['postId']),
    text: _s(j['text']),
    thumb: j['thumb'] == null ? null : _s(j['thumb']),
    read: _b(j['read']),
    createdAt: _i(j['createdAt']),
  );
}

class Message {
  Message({
    required this.id,
    required this.conversationId,
    required this.userId,
    required this.kind,
    required this.text,
    required this.mediaUrl,
    required this.post,
    required this.storyId,
    required this.reply,
    required this.reactions,
    required this.createdAt,
    this.edited = false,
    this.forwarded = false,
    this.meta,
    this.viewLimit = 0,
    this.viewsLeft = 0,
    this.opened = 0,
    this.collabStatus,
    this.expiresAt = 0,
  });
  final int id;
  final int conversationId;

  /// Yo'qoladigan xabar: shu vaqtdan keyin ko'rinmaydi (ms; 0 — doimiy)
  final int expiresAt;
  bool get expired => expiresAt > 0 && expiresAt <= DateTime.now().millisecondsSinceEpoch;

  /// 1/2/5 marta ko'riladigan rasm/video (0 — doimiy). Manzil faqat ochilganda beriladi.
  final int viewLimit;
  int viewsLeft;

  /// yuboruvchiga: necha kishi ochgan; qabul qiluvchiga: o'zi ochganmi (1/0)
  final int opened;

  /// hamkorlik taklifi kartasi: pending / accepted / declined
  final String? collabStatus;
  final int userId;
  String kind;
  String text;
  String mediaUrl;
  final Post? post;
  final int? storyId;
  final Json? reply;
  List<Json> reactions;
  final int createdAt;
  bool edited;
  final bool forwarded;

  /// fayl: {name, size}; joylashuv: {lat, lng, label}
  final Json? meta;
  factory Message.fromJson(Json j) => Message(
    id: _i(j['id']),
    conversationId: _i(j['conversationId']),
    userId: _i(j['userId']),
    kind: _s(j['kind']),
    text: _s(j['text']),
    mediaUrl: _s(j['mediaUrl']),
    post: j['post'] == null ? null : Post.fromJson(j['post'] as Json),
    storyId: j['storyId'] == null ? null : _i(j['storyId']),
    reply: j['reply'] as Json?,
    reactions: _l(j['reactions']),
    createdAt: _i(j['createdAt']),
    edited: j['edited'] == true,
    forwarded: j['forwarded'] == true,
    meta: j['meta'] is Map ? (j['meta'] as Map).cast<String, dynamic>() : null,
    viewLimit: j['viewLimit'] == null ? 0 : _i(j['viewLimit']),
    viewsLeft: j['viewsLeft'] == null ? 0 : _i(j['viewsLeft']),
    opened: j['opened'] == null ? 0 : _i(j['opened']),
    collabStatus: j['collabStatus'] as String?,
    expiresAt: j['expiresAt'] == null ? 0 : _i(j['expiresAt']),
  );
}

class Conversation {
  Conversation({
    required this.id,
    required this.isGroup,
    required this.title,
    required this.members,
    required this.lastMessage,
    required this.unread,
    required this.muted,
    required this.seenUpTo,
    required this.updatedAt,
    this.folder = 'primary',
    this.request = false,
    this.pending = false,
    this.theme = '',
    this.disappear = 0,
    this.myNickname = '',
  });
  final int id;
  final bool isGroup;

  /// Chat mavzusi ('' — oddiy) va yo'qoladigan xabarlar muddati (soniya, 0 — o'chiq)
  final String theme;
  final int disappear;

  /// Boshqalar menga shu chatda qo'ygan taxallus
  final String myNickname;
  final String title;
  final List<User> members;
  final Message? lastMessage;
  final int unread;
  final bool muted;
  final int seenUpTo;
  final int updatedAt;

  /// 'primary' yoki 'general' (bosib turib "General"ga o'tkazilgan)
  final String folder;

  /// xabar so'rovi: men hali qabul qilmaganman — javob yozib bo'lmaydi
  final bool request;

  /// men yozdim, u hali so'rovni qabul qilmagan
  final bool pending;

  /// shaxsiy chatdagi suhbatdosh tasdiqlanganmi (sarlavha yonida belgi uchun)
  bool get titleVerified => !isGroup && members.length == 1 && members.first.verified;

  String get displayTitle {
    if (title.isNotEmpty) return title;
    if (members.isEmpty) return '—';
    return members.map((m) => m.nickname.isNotEmpty ? m.nickname : (isGroup ? m.username : m.displayName)).join(', ');
  }

  factory Conversation.fromJson(Json j) => Conversation(
    id: _i(j['id']),
    isGroup: _b(j['isGroup']),
    title: _s(j['title']),
    members: _l(j['members']).map(User.fromJson).toList(),
    lastMessage: j['lastMessage'] == null ? null : Message.fromJson(j['lastMessage'] as Json),
    unread: _i(j['unread']),
    muted: _b(j['muted']),
    seenUpTo: _i(j['seenUpTo']),
    updatedAt: _i(j['updatedAt']),
    folder: _s(j['folder']).isEmpty ? 'primary' : _s(j['folder']),
    request: _b(j['request']),
    pending: _b(j['pending']),
    theme: _s(j['theme']),
    disappear: _i(j['disappear']),
    myNickname: _s(j['myNickname']),
  );
}
