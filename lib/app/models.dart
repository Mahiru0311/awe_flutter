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
    this.bio = '',
    this.followers = '12.4万',
    this.likes = '86.1万',
    this.following = '142',
    this.worksCount = 36,
  });

  final String id;
  final String name;
  final String place;
  final Color avatarColor;
  final String bio;
  final String followers;
  final String likes;
  final String following;
  final int worksCount;
}

class Post {
  const Post({
    required this.id,
    required this.words,
    required this.author,
    required this.likesLabel,
    required this.aspect,
    required this.gradient,
    this.isGallery = false,
    this.isLive = false,
    this.durationSeconds = 68,
    this.publishedLabel = '3小时前',
    this.place = '东京',
  });

  final String id;
  final String words;
  final Author author;
  final String likesLabel;
  final double aspect;
  final List<Color> gradient;
  final bool isGallery;
  final bool isLive;
  final int durationSeconds;
  final String publishedLabel;
  final String place;
}

/// 框架调试用的占位作品（第二步接入 AweCore 对应网络层）
final List<Post> demoPosts = [
  const Post(
    id: 'p1',
    words: '雨后的十字路口，暖黄灯笼和湿漉漉的柏油路反射出柔和的蓝橙对比。',
    author: Author(id: 'a1', name: '林间快门', place: '东京', avatarColor: Color(0xFF2563EB)),
    likesLabel: '1.8万',
    aspect: 0.75,
    gradient: [Color(0xFF1E3A5F), Color(0xFF0E1726), Color(0xFF9A3412)],
    durationSeconds: 68,
    place: '东京',
  ),
  const Post(
    id: 'p2',
    words: '在家做一杯干净的手冲：水温 91 度三段式注水记录。',
    author: Author(id: 'a2', name: '手冲日记', place: '上海', avatarColor: Color(0xFFB45309)),
    likesLabel: '4,320',
    aspect: 0.75,
    isGallery: true,
    gradient: [Color(0xFF78350F), Color(0xFF451A03)],
    durationSeconds: 0,
    publishedLabel: '昨天',
    place: '上海',
  ),
  const Post(
    id: 'p3',
    words: '清晨穿越雾气弥漫的林间盘山路，窗外安静得只有风声。',
    author: Author(id: 'a3', name: '远山公路', place: '北海道', avatarColor: Color(0xFF0F766E)),
    likesLabel: '9,124',
    aspect: 1.33,
    gradient: [Color(0xFF134E4A), Color(0xFF064E3B)],
    durationSeconds: 92,
    publishedLabel: '2天前',
    place: '北海道',
  ),
  const Post(
    id: 'p4',
    words: '把日落前的最后二十分钟留在海边，退潮时的光线不用调色。',
    author: Author(id: 'a4', name: '晚风与海', place: '镰仓', avatarColor: Color(0xFFDB2777)),
    likesLabel: '2.6万',
    aspect: 0.75,
    gradient: [Color(0xFF475569), Color(0xFF9F1239), Color(0xFF1E293B)],
    durationSeconds: 45,
    publishedLabel: '5小时前',
    place: '镰仓',
  ),
  const Post(
    id: 'p5',
    words: '周末整理咖啡角的小心得：陶瓷滤杯和胡桃木托盘很搭。',
    author: Author(id: 'a5', name: '器物志', place: '杭州', avatarColor: Color(0xFF4B5563)),
    likesLabel: '1,286',
    aspect: 1.25,
    isGallery: true,
    gradient: [Color(0xFF334155), Color(0xFF1F2937)],
    durationSeconds: 0,
    publishedLabel: '4天前',
    place: '杭州',
  ),
  const Post(
    id: 'p6',
    words: '夜间扫街慢门抓拍：1/60s 留住人群流动感。',
    author: Author(id: 'a6', name: '夜行光影', place: '深圳', avatarColor: Color(0xFF4F46E5)),
    likesLabel: '6,401',
    aspect: 0.75,
    gradient: [Color(0xFF312E81), Color(0xFF111827)],
    durationSeconds: 54,
    publishedLabel: '1周前',
    place: '深圳',
  ),
  const Post(
    id: 'p7',
    words: '夜晚高架上的尾灯长曝光，把城市的节奏压成一条温柔的光带。',
    author: Author(id: 'a7', name: '高架延时', place: '大阪', avatarColor: Color(0xFFEA580C)),
    likesLabel: '3.2万',
    aspect: 0.72,
    gradient: [Color(0xFF1E1B4B), Color(0xFF7C2D12), Color(0xFF0F172A)],
    durationSeconds: 38,
    publishedLabel: '6小时前',
    place: '大阪',
  ),
  const Post(
    id: 'p8',
    words: '雨滴在落地窗上慢慢汇成水痕，窗外霓虹被折成柔和的液态玻璃色块。',
    author: Author(id: 'a8', name: '窗边白噪音', place: '京都', avatarColor: Color(0xFF0284C7)),
    likesLabel: '1.1万',
    aspect: 0.85,
    gradient: [Color(0xFF0C4A6E), Color(0xFF1E293B), Color(0xFF3B0764)],
    durationSeconds: 120,
    publishedLabel: '3天前',
    place: '京都',
  ),
];
