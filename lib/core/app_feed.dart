// SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import '../app/models.dart';

/// A single server-backed page. The cursor is the next refresh index used by
/// the endpoint; hasMore is derived only from the server response.
class AppFeedPage {
  const AppFeedPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
  });

  final List<Post> items;
  final String cursor;
  final bool hasMore;
}

/// 1:1 复刻 AweCore/Net/AppFeed.swift + HomeFeed + NearbyFeed + FallFeed：
/// 均直连抖音 App 无需签名与登录的真实接口：
/// - HomeFeed：/aweme/v1/feed/（App 首页竖屏推荐流，匿名，绝不能带 sessionid）
/// - NearbyFeed：/aweme/v1/nearby/feed/（同城真实视频流，并发两批）
/// - FallFeed：/aweme/v2/fall/feed/（Protobuf 真实图文笔记/图集流）
class AppFeed {
  AppFeed._();

  static const String userAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  /// 对齐 AppFeed.swift:81：用浏览器 UA 请求 App 推荐接口会返回空
  static const String appUserAgent =
      'Aweme 41.6.0 rv:416000 (iPhone; iOS 26.0; zh_CN) Cronet';

  static const Map<String, String> mediaHeaders = {
    'User-Agent': userAgent,
    'Referer': 'https://www.douyin.com/',
  };

  static const Map<String, String> liveMediaHeaders = {
    'User-Agent': userAgent,
    'Referer': 'https://live.douyin.com/',
    'Origin': 'https://live.douyin.com',
  };

  static Future<String>? _deviceFuture;
  static int _fallRound = 0;

  static String _generateDeviceId() {
    final rng = Random.secure();
    final first = rng.nextInt(8) + 1;
    final buf = StringBuffer('$first');
    for (var i = 0; i < 15; i++) {
      buf.write(rng.nextInt(10));
    }
    return buf.toString();
  }

  /// 对齐 AppFeed.swift:9-15：随便生成一串数字存着一直用。
  /// 每次都换的话抖音会把每次启动当成新机器，推荐内容翻来覆去就那些。
  static Future<String> _deviceId() =>
      _deviceFuture ??= _loadOrCreateDeviceId();

  static Future<String> _loadOrCreateDeviceId() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File(
        '${dir.path}${Platform.pathSeparator}awe_device_id.txt',
      );
      if (await file.exists()) {
        final saved = (await file.readAsString()).trim();
        if (RegExp(r'^\d{15,16}$').hasMatch(saved)) return saved;
      }
      final fresh = _generateDeviceId();
      await file.writeAsString(fresh, flush: true);
      return fresh;
    } catch (_) {
      // 拿不到私有目录时退回内存值，至少本次进程内保持一致
      return _generateDeviceId();
    }
  }

  /// 推荐：App 首页那条流（匿名，不能带账号）。
  /// 对齐 iOS HomeFeed.round：进程内单调递增，下拉刷新也不回到第 1 轮，
  /// 否则每次刷新都是同一批首屏内容。
  static int _homeRound = 0;

  static Future<AppFeedPage> fetchHomeFeedPage({String cursor = '0'}) async {
    final round = ++_homeRound;
    final uri = Uri.https('aweme.snssdk.com', '/aweme/v1/feed/', {
      'aid': '1128',
      'app_name': 'aweme',
      'version_code': '416000',
      'device_platform': 'iphone',
      'os_version': '26.0',
      'ac': 'wifi',
      'device_id': await _deviceId(),
      'count': '20',
      'pull_type': round == 1 ? '0' : '2',
      'refresh_index': '$round',
      'type': '0',
      'version_name': '41.6.0',
    });

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, appUserAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return AppFeedPage(items: const [], cursor: '$round', hasMore: false);
      }
      final rawList = decoded['aweme_list'];
      if (rawList is! List) {
        return AppFeedPage(items: const [], cursor: '$round', hasMore: false);
      }

      final posts = <Post>[];
      final seen = <String>{};
      for (final item in rawList) {
        if (item is! Map<String, dynamic>) continue;
        final post = _parseAweme(item);
        // 对齐 HomeFeed.swift:93：超过 3 分钟的横屏长视频不要
        if (post != null && post.durationSeconds <= 180 && seen.add(post.id)) {
          posts.add(post);
        }
      }
      return AppFeedPage(
        items: posts,
        cursor: '$round',
        hasMore: _serverHasMore(decoded['has_more']),
      );
    } finally {
      client.close(force: false);
    }
  }

  /// 兼容旧调用方；分页业务应使用 fetchHomeFeedPage。
  static Future<List<Post>> fetchHomeFeed() async =>
      (await fetchHomeFeedPage()).items;

  static bool _serverHasMore(dynamic value) =>
      value == true || value == 1 || value == '1';

  /// 并发拉取真实视频（NearbyFeed）+ 真实图集笔记（FallFeed）
  static Future<List<Post>> fetchRealPosts({
    String city = '110000',
    int count = 20,
  }) async {
    final results = await Future.wait<List<Post>>([
      _fetchNearbyVideos(city: city, count: count).catchError((_) => <Post>[]),
      _fetchFallNotes().catchError((_) => <Post>[]),
    ]);
    final videos = results[0];
    final notes = results[1];
    if (videos.isEmpty && notes.isEmpty) {
      throw const HttpException('未能从抖音免签接口获取内容');
    }

    // 按 Awe 瀑布流节奏交错排列视频与真实图集
    final merged = <Post>[];
    final seen = <String>{};
    var vi = 0;
    var ni = 0;
    while (vi < videos.length || ni < notes.length) {
      for (var k = 0; k < 2 && vi < videos.length; k++, vi++) {
        if (seen.add(videos[vi].id)) merged.add(videos[vi]);
      }
      if (ni < notes.length) {
        if (seen.add(notes[ni].id)) merged.add(notes[ni]);
        ni++;
      }
    }
    return merged;
  }

  /// 同城真实视频流分页。每页按顺序请求两个 refresh_index，
  /// 第二批失败时保留其游标，供下一次触底重试。
  /// 对齐 iOS NearbyFeed.round：进程内单调递增（每次前进两轮），
  /// 下拉刷新不回到第 1 轮。
  static int _nearbyRound = 0;

  static Future<AppFeedPage> fetchNearbyPage({
    String city = '110000',
    String cursor = '0',
    int count = 20,
  }) async {
    final base = int.tryParse(cursor) ?? 0;
    final start = base > 0 ? base : _nearbyRound;
    final firstRound = start + 1;
    final secondRound = start + 2;
    if (secondRound > _nearbyRound) _nearbyRound = secondRound;
    final first = await _fetchNearbyRoundPage(
      city: city,
      count: count,
      round: firstRound,
    );

    // 两批请求按 refresh_index 顺序执行。如果第二批临时失败，先返回第一批，
    // 游标停在第一批；下次触底会从失败的第二批重试，而不是跳过该轮。
    AppFeedPage second;
    try {
      second = await _fetchNearbyRoundPage(
        city: city,
        count: count,
        round: secondRound,
      );
    } catch (_) {
      if (first.items.isEmpty && !first.hasMore) rethrow;
      return AppFeedPage(
        items: first.items,
        cursor: '$firstRound',
        hasMore: true,
      );
    }

    final seen = <String>{};
    final items = <Post>[
      for (final page in [first, second])
        for (final post in page.items)
          if (seen.add(post.id)) post,
    ];
    return AppFeedPage(
      items: items,
      cursor: '$secondRound',
      hasMore: first.hasMore || second.hasMore,
    );
  }

  /// 兼容现有非分页调用方。
  static Future<List<Post>> fetchNearby({String city = '110000'}) async =>
      (await fetchNearbyPage(city: city)).items;

  /// Nearby 视频与 Fall 图集的单次组合回退，不参与持续分页。
  static Future<List<Post>> _fetchNearbyVideos({
    required String city,
    required int count,
  }) async {
    return (await fetchNearbyPage(city: city, count: count)).items;
  }

  static Future<AppFeedPage> _fetchNearbyRoundPage({
    required String city,
    required int count,
    required int round,
  }) async {
    final params = <String, String>{
      'aid': '1128',
      'app_name': 'aweme',
      'version_code': '416000',
      'device_platform': 'iphone',
      'os_version': '26.0',
      'ac': 'wifi',
      'device_id': await _deviceId(),
      'count': '$count',
      'pull_type': round == 1 ? '0' : '2',
      'refresh_index': '$round',
      'city': city,
      'feed_style': '0',
    };

    final uri = Uri.https('aweme.snssdk.com', '/aweme/v1/nearby/feed/', params);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return AppFeedPage(items: const [], cursor: '$round', hasMore: false);
      }
      final rawList = decoded['aweme_list'];
      if (rawList is! List) {
        return AppFeedPage(items: const [], cursor: '$round', hasMore: false);
      }

      final posts = <Post>[];
      final seen = <String>{};
      for (final item in rawList) {
        if (item is! Map<String, dynamic>) continue;
        final post = _parseAweme(item);
        if (post != null && seen.add(post.id)) {
          posts.add(post);
        }
      }
      return AppFeedPage(
        items: posts,
        cursor: '$round',
        hasMore: _serverHasMore(decoded['has_more']),
      );
    } finally {
      client.close(force: false);
    }
  }

  /// 1:1 复刻 AweCore/Net/FallFeed.swift（Protobuf 最小解码器）
  static Future<List<Post>> _fetchFallNotes() async {
    _fallRound += 1;
    final params = <String, String>{
      'aid': '1128',
      'app_name': 'aweme',
      'version_code': '416000',
      'device_platform': 'iphone',
      'os_version': '26.0',
      'ac': 'wifi',
      'device_id': await _deviceId(),
      'count': '20',
      'pull_type': _fallRound == 1 ? '0' : '2',
      'refresh_index': '$_fallRound',
    };

    final uri = Uri.https('aweme.snssdk.com', '/aweme/v2/fall/feed/', params);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode != 200) {
        return const [];
      }
      final contentType = response.headers.contentType?.mimeType ?? '';
      if (!contentType.contains('protobuf')) {
        return const [];
      }
      final chunks = <int>[];
      await for (final chunk in response) {
        chunks.addAll(chunk);
      }
      final root = _Proto(Uint8List.fromList(chunks));
      final posts = <Post>[];
      for (final raw in root.allBytes(5)) {
        final note = _parseFallNote(_Proto(raw));
        if (note != null) posts.add(note);
      }
      return posts;
    } finally {
      client.close(force: false);
    }
  }

  /// 1:1 复刻 FallFeed.swift:24-31：跳过 Android/iOS 解不开的 .image (H.266)；
  /// heic 比 jpeg 小一半多，先用它
  static String? _pickFallPicture(_Proto p) {
    final all = <String>[
      ...p.texts(2),
      ...p.texts(3),
    ].where((u) => u.startsWith('http')).toList();
    for (final ext in const ['heic', 'jpeg', 'jpg', 'webp', 'png']) {
      for (final u in all) {
        final path = Uri.tryParse(u)?.path.toLowerCase() ?? '';
        if (path.endsWith('.$ext')) {
          return u.replaceFirst('http://', 'https://');
        }
      }
    }
    return null;
  }

  static Post? _parseFallNote(_Proto a) {
    if (a.intVal(30) != 68) return null;
    final id = a.text(1);
    final who = a.message(4);
    if (id == null || id.isEmpty || who == null) return null;

    final pictures = a.allBytes(180).map(_Proto.new).toList();
    if (pictures.isEmpty) return null;
    final urls = <String>[];
    for (final pic in pictures) {
      final u = _pickFallPicture(pic);
      if (u != null) urls.add(u);
    }
    // 对齐 FallFeed.swift:37：有一张解不开就整条不要，避免图集缺图错位
    if (urls.isEmpty || urls.length != pictures.length) return null;

    final first = pictures.first;
    final w = first.intVal(6) ?? 3;
    final h = first.intVal(5) ?? 4;
    final aspect = (w > 0 && h > 0) ? w / h : 0.75;

    final stats = a.message(10);
    final sound = a.message(5);
    final musicUrl = sound?.message(10)?.texts(2).firstOrNull;
    final avatarUrl = who
        .message(7)
        ?.texts(2)
        .firstOrNull
        ?.replaceFirst('http://', 'https://');

    final palette =
        _fallbackPalettes[id.hashCode.abs() % _fallbackPalettes.length];
    return Post(
      id: id,
      author: Author(
        id: who.text(191) ?? who.text(1) ?? id,
        name: (who.text(3) ?? '').trim().isEmpty ? '抖音用户' : who.text(3)!.trim(),
        place: '',
        avatarColor: palette.first,
        avatarUrl: avatarUrl,
        uid: who.text(1),
      ),
      words: (a.text(2) ?? '').trim(),
      publishedLabel: _relativeTime(a.intVal(3)),
      place: '图文',
      durationSeconds: 0,
      likesLabel: _shortCount(stats?.intVal(3) ?? 0),
      commentsLabel: _shortCount(stats?.intVal(2) ?? 0),
      collectsLabel: _shortCount(stats?.intVal(11) ?? 0),
      sharesLabel: _shortCount(stats?.intVal(6) ?? 0),
      gradient: palette,
      aspect: aspect,
      isGallery: true,
      coverUrl: urls.first,
      imageUrls: urls,
      musicUrl: musicUrl?.replaceFirst('http://', 'https://'),
      awemeType: 68,
      isReal: true,
    );
  }

  static Post? _parseAweme(Map<String, dynamic> a) {
    final id = a['aweme_id']?.toString();
    if (id == null || id.isEmpty) return null;
    if (a['is_ads'] == true || a['raw_ad_data'] != null) return null;
    if (a['aweme_type'] == 101) return null;

    final video = a['video'];
    if (video is! Map<String, dynamic>) return null;

    final playAddr = video['play_addr'];
    final playList = playAddr is Map<String, dynamic>
        ? playAddr['url_list']
        : null;
    // 1:1 对齐 DouyinBridge.swift:1273-1283：直连 CDN(douyinvod) 易返回 403，优先选 /aweme/v1/play/ 重定向地址
    final videoUrl = _pickRedirectUrl(playList) ?? _firstHttpUrl(playList);
    if (videoUrl == null) return null;

    // 1:1 对齐 DouyinBridge.swift:1290-1292：优先 origin_cover（竖屏原比例首帧）
    final originCover = video['origin_cover'];
    final cover = video['cover'];
    final coverUrl =
        _firstHttpUrl(
          originCover is Map<String, dynamic> ? originCover['url_list'] : null,
        ) ??
        _firstHttpUrl(cover is Map<String, dynamic> ? cover['url_list'] : null);

    final durationMs = (video['duration'] as num?)?.toInt() ?? 0;
    final durationSec = max(1, (durationMs / 1000).round());

    // 画面比例：iOS FeedCell/FeedPager 直接使用服务端给的原始宽高比来算 mediaSize，
    // 之前这里没有给真实作品赋值（默认 0.75），导致竖屏/横屏视频都被按 4:3 裁切或留白。
    final playAddrMap = playAddr is Map<String, dynamic> ? playAddr : null;
    var vw = (video['width'] as num?)?.toInt() ?? 0;
    var vh = (video['height'] as num?)?.toInt() ?? 0;
    if (vw <= 0 || vh <= 0) {
      vw = (playAddrMap?['width'] as num?)?.toInt() ?? 0;
      vh = (playAddrMap?['height'] as num?)?.toInt() ?? 0;
    }
    final double aspect;
    if (vw > 0 && vh > 0) {
      aspect = vw / vh;
    } else if (durationSec > 0 && (a['aweme_type'] as num?)?.toInt() == 68) {
      aspect = 0.75;
    } else {
      // 抖音默认竖屏 9:16；宁可先按竖屏铺满，视频初始化后再按真实尺寸校正一次
      aspect = 0.5625;
    }

    final authorMap = a['author'] is Map<String, dynamic>
        ? a['author'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final authorName = (authorMap['nickname']?.toString() ?? '').trim();
    final avatarThumb = authorMap['avatar_thumb'];
    final avatarUrl = _firstHttpUrl(
      avatarThumb is Map<String, dynamic> ? avatarThumb['url_list'] : null,
    );

    final music = a['music'];
    final musicUrl = music is Map<String, dynamic>
        ? _firstHttpUrl(
            music['play_url'] is Map<String, dynamic>
                ? (music['play_url'] as Map<String, dynamic>)['url_list']
                : null,
          )
        : null;

    final stats = a['statistics'] is Map<String, dynamic>
        ? a['statistics'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final diggCount = (stats['digg_count'] as num?)?.toInt() ?? 0;
    final commentCount = (stats['comment_count'] as num?)?.toInt() ?? 0;
    final collectCount = (stats['collect_count'] as num?)?.toInt() ?? 0;
    final shareCount = (stats['share_count'] as num?)?.toInt() ?? 0;

    final createTime = (a['create_time'] as num?)?.toInt();
    final cityName = (a['city']?.toString() ?? '').trim();

    final palette =
        _fallbackPalettes[id.hashCode.abs() % _fallbackPalettes.length];
    final qualities = _parseQualities(video);

    return Post(
      id: id,
      author: Author(
        id:
            authorMap['sec_uid']?.toString() ??
            authorMap['uid']?.toString() ??
            id,
        name: authorName.isEmpty ? '抖音用户' : authorName,
        place: cityName,
        avatarColor: palette.first,
        avatarUrl: avatarUrl,
        uid: authorMap['uid']?.toString(),
      ),
      words: (a['desc']?.toString() ?? '').trim(),
      publishedLabel: _relativeTime(createTime),
      place: cityName.isEmpty ? '推荐' : cityName,
      durationSeconds: durationSec,
      likesLabel: _shortCount(diggCount),
      commentsLabel: _shortCount(commentCount),
      collectsLabel: _shortCount(collectCount),
      sharesLabel: _shortCount(shareCount),
      gradient: palette,
      aspect: aspect,
      videoUrl: videoUrl,
      coverUrl: coverUrl,
      musicUrl: musicUrl,
      awemeType: (a['aweme_type'] as num?)?.toInt() ?? 0,
      qualities: qualities,
      isReal: true,
    );
  }

  /// 解析 video.bit_rate（或 gears）成多档清晰度，按分辨率从高到低
  static List<VideoQuality> _parseQualities(Map<String, dynamic> video) {
    final raw = (video['bit_rate'] is List)
        ? video['bit_rate'] as List
        : (video['gears'] is List ? video['gears'] as List : const []);
    final out = <VideoQuality>[];
    final seen = <String>{};
    for (final r in raw) {
      if (r is! Map) continue;
      // 对齐 iOS withAudio/decodable/weakGear：dash 档没有音轨，末位 _2 是 ByteVC2
      // 解不了，弱网档 adapt_lowest/lower ≤1080p 不进清晰度列表。
      final gear = (r['gear_name'] ?? r['quality_type'] ?? '').toString();
      final format = (r['format'] ?? '').toString();
      if (format.isNotEmpty && format != 'mp4') continue;
      if (RegExp(r'_2$').hasMatch(gear)) continue;
      final h = (r['height'] as num?)?.toInt() ?? 0;
      final w = (r['width'] as num?)?.toInt() ?? 0;
      final res = h > 0 && w > 0 ? (h < w ? h : w) : h;
      if (RegExp(r'adapt_lowest|lower', caseSensitive: false).hasMatch(gear) &&
          res <= 1080) {
        continue;
      }
      final addr = r['play_addr'] is Map ? r['play_addr'] as Map : null;
      final url =
          _pickRedirectUrl(addr?['url_list']) ??
          _firstHttpUrl(addr?['url_list']);
      if (url == null) continue;
      var title = '';
      final m = RegExp(r'(\d{3,4})[pP]?').firstMatch(gear);
      if (m != null) {
        title = '${m.group(1)}P';
      } else if (h > 0) {
        title = '${h}P';
      } else if (w > 0) {
        title = '${(w / 16 * 9).round()}P';
      } else {
        continue;
      }
      if (!seen.add(title)) continue;
      out.add(VideoQuality(title: title, url: url));
    }
    out.sort((a, b) {
      int val(String s) =>
          int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      return val(b.title).compareTo(val(a.title));
    });
    return out;
  }

  static String? _pickRedirectUrl(dynamic list) {
    if (list is! List) return null;
    for (final e in list) {
      if (e is String &&
          e.contains('/aweme/v1/play/') &&
          (e.startsWith('https://') || e.startsWith('http://'))) {
        return e.replaceFirst('http://', 'https://');
      }
    }
    return null;
  }

  static String? _firstHttpUrl(dynamic list) {
    if (list is! List) return null;
    for (final e in list) {
      if (e is String &&
          (e.startsWith('https://') || e.startsWith('http://'))) {
        return e.replaceFirst('http://', 'https://');
      }
    }
    return null;
  }

  static String _shortCount(int n) {
    if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
    return '$n';
  }

  static String _relativeTime(int? unixSeconds) {
    if (unixSeconds == null || unixSeconds <= 0) return '刚刚';
    final diff = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000))
        .inSeconds;
    if (diff < 60) return '刚刚';
    if (diff < 3600) return '${diff ~/ 60}分钟前';
    if (diff < 86400) return '${diff ~/ 3600}小时前';
    if (diff < 604800) return '${diff ~/ 86400}天前';
    final dt = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
    return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  static const List<List<Color>> _fallbackPalettes = [
    [Color(0xFF1F2937), Color(0xFF111827)],
    [Color(0xFF27272A), Color(0xFF09090B)],
    [Color(0xFF1E293B), Color(0xFF0F172A)],
    [Color(0xFF2E1065), Color(0xFF0F172A)],
  ];
}

/// 1:1 复刻 FallFeed.swift:51-92 最小 Protobuf 解码器
class _Proto {
  _Proto(Uint8List data) {
    var i = 0;
    int? varint() {
      var out = 0;
      var shift = 0;
      while (i < data.length && shift < 64) {
        final b = data[i++];
        out |= (b & 0x7f) << shift;
        if (b < 0x80) return out;
        shift += 7;
      }
      return null;
    }

    while (i < data.length) {
      final key = varint();
      if (key == null) return;
      final field = key >> 3;
      if (field <= 0 || field >= 100000) return;
      switch (key & 7) {
        case 0:
          final v = varint();
          if (v == null) return;
          (_ints[field] ??= <int>[]).add(v);
        case 1:
          i += 8;
        case 5:
          i += 4;
        case 2:
          final n = varint();
          if (n == null || n < 0 || n > data.length - i) return;
          (_bytes[field] ??= <Uint8List>[]).add(
            Uint8List.sublistView(data, i, i + n),
          );
          i += n;
        default:
          return;
      }
    }
  }

  final Map<int, List<int>> _ints = {};
  final Map<int, List<Uint8List>> _bytes = {};

  List<Uint8List> allBytes(int field) => _bytes[field] ?? const [];
  int? intVal(int field) => _ints[field]?.lastOrNull;
  _Proto? message(int field) {
    final first = _bytes[field]?.firstOrNull;
    return first == null ? null : _Proto(first);
  }

  List<String> texts(int field) =>
      allBytes(field).map((b) => utf8.decode(b, allowMalformed: true)).toList();

  String? text(int field) => texts(field).firstOrNull;
}
