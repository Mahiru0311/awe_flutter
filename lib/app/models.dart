// SPDX-License-Identifier: GPL-3.0-only
import 'package:flutter/widgets.dart';

/// 对应 Awe/Shared/StreamTabs.swift 的四条流
enum StreamKind {
  live('直播'),
  nearby('同城'),
  following('关注'),
  recommended('推荐');

  const StreamKind(this.title);
  final String title;
}

class Author {
  const Author({
    required this.id,
    required this.name,
    this.place = '',
    this.avatarColor = const Color(0xFF2563EB),
    this.avatarUrl,
    this.bio = '',
    this.followers = '12.4万',
    this.likes = '86.1万',
    this.following = '142',
    this.worksCount = 36,
    this.uid,
  });

  final String id;
  final String name;
  final String place;
  final Color avatarColor;
  final String? avatarUrl;
  final String bio;
  final String followers;
  final String likes;
  final String following;
  final int worksCount;
  final String? uid;
}

/// 对应 iOS AweCore Gear / Quality：一条视频的某档清晰度
class VideoQuality {
  const VideoQuality({required this.title, required this.url});
  final String title;
  final String url;
}

/// 对应 DouyinBridge.swift 的真实评论结构（DYComment）
class CommentItem {
  const CommentItem({
    required this.id,
    required this.text,
    required this.name,
    this.avatarUrl,
    this.digg = 0,
    this.time = 0,
    this.replies = 0,
    this.ip,
    this.userDigged = false,
    this.imageUrls = const [],
    this.replyToName,
    this.uid,
    this.isAuthor = false,
  });

  final String id;
  final String text;
  final String name;
  final String? avatarUrl;
  final int digg;
  final int time;
  final int replies;
  final String? ip;
  final bool userDigged;
  final List<String> imageUrls;
  final String? replyToName;
  final String? uid;
  final bool isAuthor;

  CommentItem copyWith({int? digg, bool? userDigged}) => CommentItem(
        id: id,
        text: text,
        name: name,
        avatarUrl: avatarUrl,
        digg: digg ?? this.digg,
        time: time,
        replies: replies,
        ip: ip,
        userDigged: userDigged ?? this.userDigged,
        imageUrls: imageUrls,
        replyToName: replyToName,
        uid: uid,
        isAuthor: isAuthor,
      );

  String get likesLabel =>
      digg >= 10000 ? '${(digg / 10000).toStringAsFixed(1)}万' : '$digg';

  String get timeLabel {
    if (time <= 0) return '';
    final diff = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(time * 1000))
        .inSeconds;
    if (diff < 60) return '刚刚';
    if (diff < 3600) return '${diff ~/ 60}分钟前';
    if (diff < 86400) return '${diff ~/ 3600}小时前';
    if (diff < 604800) return '${diff ~/ 86400}天前';
    final dt = DateTime.fromMillisecondsSinceEpoch(time * 1000);
    return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  String get meta {
    final t = timeLabel;
    final loc = (ip ?? '').trim();
    if (t.isNotEmpty && loc.isNotEmpty) return '$t · $loc';
    return t.isNotEmpty ? t : loc;
  }
}

class Post {
  const Post({
    required this.id,
    required this.words,
    required this.author,
    required this.likesLabel,
    this.collectsLabel = '0',
    this.sharesLabel = '0',
    this.commentsLabel = '0',
    this.aspect = 0.75,
    required this.gradient,
    this.isGallery = false,
    this.isLive = false,
    this.durationSeconds = 68,
    this.publishedLabel = '3小时前',
    this.place = '东京',
    this.videoUrl,
    this.coverUrl,
    this.imageUrls = const [],
    this.musicUrl,
    this.awemeType = 0,
    this.userDigged = false,
    this.isCollected = false,
    this.isReal = false,
    this.qualities = const [],
  });

  final String id;
  final String words;
  final Author author;
  final String likesLabel;
  final String collectsLabel;
  final String sharesLabel;
  final String commentsLabel;
  final double aspect;
  final List<Color> gradient;
  final bool isGallery;
  final bool isLive;
  final int durationSeconds;
  final String publishedLabel;
  final String place;
  final String? videoUrl;
  final String? coverUrl;
  final List<String> imageUrls;
  final String? musicUrl;
  final int awemeType;
  final bool userDigged;
  final bool isCollected;
  final bool isReal;
  final List<VideoQuality> qualities;

  /// 对应 DouyinBridge.swift:59：107 = 西瓜视频 → 1，其余 0
  int get diggItemType => awemeType == 107 ? 1 : 0;
}

/// 仅作首次启动断网/加载前兜底的占位作品（一旦联网拉取成功立即被真实数据替换）
final List<Post> demoPosts = [
  const Post(
    id: 'p1',
    words: '正在连接抖音获取真实视频流…',
    author: Author(id: 'a1', name: 'Awe', place: '加载中', avatarColor: Color(0xFF2563EB)),
    likesLabel: '0',
    collectsLabel: '0',
    sharesLabel: '0',
    commentsLabel: '0',
    aspect: 0.75,
    gradient: [Color(0xFF1E293B), Color(0xFF0F172A)],
    durationSeconds: 0,
    publishedLabel: '刚刚',
    place: '连接中',
  ),
];
