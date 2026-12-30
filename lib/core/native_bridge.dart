// SPDX-License-Identifier: GPL-3.0-only
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../app/models.dart';
import 'app_feed.dart';

/// 原生能力桥：系统相册写入（MediaStore）、系统分享、外部链接、相册选图。
/// 对应 iOS PhotoSaver / ShareFile / PhotosPicker。
class NativeBridge {
  NativeBridge._();

  static const MethodChannel _channel = MethodChannel('com.huami.awe/native');
  static final Random _random = Random.secure();

  /// 打开系统相册选一张图，原生侧负责方向/尺寸处理与压缩（≤10MB，最长边 2560）。
  static Future<({Uint8List bytes, int width, int height, String format})?>
  pickImage() async {
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('pickImage');
    if (raw == null) return null;
    final bytes = raw['bytes'];
    if (bytes is! Uint8List || bytes.isEmpty) return null;
    return (
      bytes: bytes,
      width: (raw['width'] as num?)?.toInt() ?? 0,
      height: (raw['height'] as num?)?.toInt() ?? 0,
      format: (raw['format'] ?? 'jpeg').toString(),
    );
  }

  static Future<bool> saveToGallery(
    String path, {
    required String mime,
    required bool isVideo,
    required String name,
  }) async {
    final ok = await _channel.invokeMethod<String>('saveToGallery', {
      'path': path,
      'mime': mime,
      'isVideo': isVideo,
      'name': name,
    });
    return ok == 'ok';
  }

  static Future<bool> shareText(String text) async {
    final ok = await _channel.invokeMethod<bool>('shareText', {'text': text});
    return ok == true;
  }

  static Future<bool> openUrl(String url) async {
    final ok = await _channel.invokeMethod<bool>('openUrl', {'url': url});
    return ok == true;
  }

  /// 下载作品媒体到应用临时目录（带抖音 Referer/UA，跟随 CDN 重定向）。
  /// 图集返回多张图，视频返回一个 mp4 文件。
  static Future<({List<String> files, bool isVideo})> downloadPost(
    Post post, {
    String? videoUrl,
  }) async {
    final dir = await getTemporaryDirectory();
    final sub = Directory('${dir.path}/awe_download');
    if (!await sub.exists()) await sub.create(recursive: true);
    final sources = <String>[
      if (post.isGallery) ...post.imageUrls,
      if (!post.isGallery) (videoUrl ?? post.videoUrl ?? ''),
    ].where((e) => e.isNotEmpty).toList();
    if (sources.isEmpty) {
      throw Exception('该作品无法保存');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 20);
    final files = <String>[];
    final createdFiles = <String>[];
    final safePostId = post.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final taskId = '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_${_random.nextInt(1 << 32).toRadixString(36)}';
    try {
      for (var i = 0; i < sources.length; i++) {
        final uri = Uri.tryParse(sources[i]);
        // AndroidManifest 禁止明文流量；下载端也只接受 HTTPS，避免策略与实现不一致。
        if (uri == null || uri.scheme != 'https') {
          continue;
        }
        final request = await client.getUrl(uri);
        request.headers.set(HttpHeaders.userAgentHeader, AppFeed.userAgent);
        request.headers.set(
          HttpHeaders.refererHeader,
          'https://www.douyin.com/',
        );
        request.headers.set(HttpHeaders.acceptHeader, '*/*');
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.statusCode != 200) {
          await response.drain<void>();
          throw Exception('下载失败（HTTP ${response.statusCode}）');
        }
        final ext = post.isGallery
            ? _imageExt(response.headers.contentType?.mimeType, uri)
            : 'mp4';
        final file = File('${sub.path}/awe_${safePostId}_${taskId}_$i.$ext');
        createdFiles.add(file.path);
        await response.pipe(file.openWrite());
        if (await file.length() == 0) {
          throw Exception('下载失败（空文件）');
        }
        files.add(file.path);
      }
    } catch (_) {
      // 连当前尚未完成的文件也纳入清理，避免 pipe 中断留下残片。
      for (final path in createdFiles) {
        try { await File(path).delete(); } catch (_) {}
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
    if (files.isEmpty) throw Exception('该作品无法保存');
    return (files: files, isVideo: !post.isGallery);
  }

  static String _imageExt(String? mime, Uri uri) {
    final m = (mime ?? '').toLowerCase();
    if (m.contains('png')) return 'png';
    if (m.contains('webp')) return 'webp';
    if (m.contains('gif')) return 'gif';
    if (m.contains('heic')) return 'heic';
    final p = uri.path.toLowerCase();
    if (p.endsWith('.png')) return 'png';
    if (p.endsWith('.webp')) return 'webp';
    if (p.endsWith('.heic')) return 'heic';
    return 'jpg';
  }

  /// 保存到系统相册：下载媒体后逐张写入 MediaStore。
  static Future<int> savePostToGallery(Post post, {String? videoUrl}) async {
    final result = await downloadPost(post, videoUrl: videoUrl);
    var saved = 0;
    try {
      for (var i = 0; i < result.files.length; i++) {
        final path = result.files[i];
        final isVideo = result.isVideo;
        final ext = path.split('.').last.toLowerCase();
        final mime = isVideo
            ? 'video/mp4'
            : (ext == 'png'
                  ? 'image/png'
                  : (ext == 'webp'
                        ? 'image/webp'
                        : (ext == 'gif'
                              ? 'image/gif'
                              : (ext == 'heic' ? 'image/heic' : 'image/jpeg'))));
        final stamp = DateTime.now().millisecondsSinceEpoch;
        final name = 'Awe_${post.id}_${stamp}_$i.$ext';
        final ok = await saveToGallery(
          path,
          mime: mime,
          isVideo: isVideo,
          name: name,
        );
        if (ok) saved++;
      }
      return saved;
    } finally {
      for (final path in result.files) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
    }
  }
}
