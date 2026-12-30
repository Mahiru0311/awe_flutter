// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'native_bridge.dart';

/// 评论配图上传结果（对应 iOS DYImageXUploadResult）
class CommentImage {
  CommentImage({
    required this.uri,
    required this.width,
    required this.height,
    required this.format,
    required this.bytes,
    required this.previewMime,
  });

  final String uri;
  final int width;
  final int height;
  final String format;
  final Uint8List bytes;
  final String previewMime;
  String? _previewPath;

  /// 本地预览文件（发送成功后插入本地评论用 file:// URI）。
  Future<String?> ensurePreviewFile() async {
    final cached = _previewPath;
    if (cached != null) return cached;
    try {
      final dir = await getTemporaryDirectory();
      final ext = format == 'png' ? 'png' : 'jpg';
      final file = File(
        '${dir.path}/awe_comment_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      await file.writeAsBytes(bytes, flush: true);
      _previewPath = file.uri.toString();
      return _previewPath;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toPublishFields() => {
    'uri': uri,
    'width': width,
    'height': height,
    'format': format,
  };
}

/// 评论发图：ImageX 三步上传（ApplyImageUpload → 上传本体 → CommitImageUpload）。
/// 1:1 移植自 AweCore/Net/DYImageXUploader.swift（AWS4 签名 + CRC32）。
class CommentImageUploader {
  CommentImageUploader._();

  static const String _gateway = 'https://imagex.bytedanceapi.com';
  static const String _region = 'cn-north-1';
  static const String _service = 'imagex';
  static const String _apiVersion = '2018-08-01';
  static const String _origin = 'https://www.douyin.com';

  /// 从相册选一张图并上传到 ImageX，返回可发评论的图片信息。
  /// 用户取消返回 null；失败抛异常（携带可读错误）。
  static Future<CommentImage?> pickAndUpload({
    required Future<Map<String, dynamic>> Function() fetchAuth,
    String uid = '0',
  }) async {
    final picked = await NativeBridge.pickImage();
    if (picked == null) return null;
    if (picked.bytes.isEmpty) throw Exception('图片是空的');
    if (picked.bytes.length > 10 * 1024 * 1024) {
      throw Exception('图片不能超过 10 MB');
    }
    final auth = await fetchAuth();
    final status = (auth['status'] as num?)?.toInt() ?? 0;
    final code = (auth['code'] as num?)?.toInt();
    final msg = (auth['msg'] ?? '').toString();
    if (code == 8) {
      throw Exception('抖音未登录：登录后才能发图片评论');
    }
    if (status != 200) {
      throw Exception(msg.isNotEmpty ? msg : '获取上传凭证失败（HTTP $status）');
    }
    final ak = (auth['ak'] ?? '').toString();
    final sk = (auth['sk'] ?? '').toString();
    final token = (auth['token'] ?? '').toString();
    final sid = (auth['sid'] ?? '').toString();
    if ((code ?? -1) != 0 ||
        ak.isEmpty ||
        sk.isEmpty ||
        token.isEmpty ||
        sid.isEmpty) {
      throw Exception(msg.isNotEmpty ? msg : '图片上传失败（${code ?? -1}）');
    }
    final nowMs = (auth['now'] as num?)?.toDouble();
    final serverTime = (nowMs != null && nowMs > 0)
        ? DateTime.fromMillisecondsSinceEpoch(nowMs.toInt())
        : null;
    final cred = _Cred(
      ak: ak,
      sk: sk,
      token: token,
      sid: sid,
      uid: uid.isEmpty ? '0' : uid,
      clockOffsetSeconds: serverTime == null
          ? 0
          : (serverTime.difference(DateTime.now()).inSeconds.abs() > 60
                ? serverTime.difference(DateTime.now()).inSeconds
                : 0),
    );
    final uploaded = await _upload(picked.bytes, picked.format, cred);
    final defaultMime = picked.format == 'png' ? 'image/png' : 'image/jpeg';
    return CommentImage(
      uri: uploaded.$1,
      width: uploaded.$2,
      height: uploaded.$3,
      format: uploaded.$4,
      bytes: picked.bytes,
      previewMime: defaultMime,
    );
  }

  static Future<(String, int, int, String)> _upload(
    Uint8List data,
    String format,
    _Cred cred,
  ) async {
    // 1) ApplyImageUpload
    final nonce = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final applyQuery = <String, String>{
      'Action': 'ApplyImageUpload',
      'Version': _apiVersion,
      'ServiceId': cred.sid,
      'NeedFallback': 'true',
      'FileSize': '${data.length}',
      's': nonce,
    };
    final applyBody = await _send(
      _signedRequest('GET', applyQuery, null, cred),
      step: '申请',
    );
    final applyRoot = jsonDecode(utf8.decode(applyBody));
    _throwIfError(applyRoot, '申请');
    final uploadAddress =
        (applyRoot['Result'] as Map?)?['UploadAddress'] as Map?;
    final hosts = uploadAddress?['UploadHosts'] as List?;
    final storeInfos = uploadAddress?['StoreInfos'] as List?;
    final host = hosts?.isNotEmpty == true ? hosts!.first.toString() : '';
    final store = storeInfos?.isNotEmpty == true
        ? storeInfos!.first as Map
        : null;
    final storeUri = (store?['StoreUri'] ?? '').toString();
    final auth = (store?['Auth'] ?? '').toString();
    final sessionKey = (uploadAddress?['SessionKey'] ?? '').toString();
    if (host.isEmpty ||
        storeUri.isEmpty ||
        auth.isEmpty ||
        sessionKey.isEmpty) {
      throw Exception('图片上传失败（申请）');
    }
    final extraHeaders = <String, String>{};
    final rawHeaders = uploadAddress?['UploadHeader'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        if (v != null) extraHeaders[k.toString()] = v.toString();
      });
    }

    // 2) 上传本体
    final uploadUri = Uri.parse('https://$host/upload/v1/$storeUri');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.postUrl(uploadUri);
      extraHeaders.forEach((k, v) => req.headers.set(k, v));
      req.headers.set(HttpHeaders.authorizationHeader, auth);
      req.headers.set('Content-CRC32', _crc32Hex(data));
      req.headers.set('X-Storage-U', Uri.encodeComponent(cred.uid));
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/octet-stream',
      );
      req.headers.set(
        'content-disposition',
        'attachment; filename="comment.${format == 'png' ? 'png' : 'jpg'}"',
      );
      req.headers.set('origin', _origin);
      req.headers.set(HttpHeaders.refererHeader, '$_origin/');
      req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      req.contentLength = data.length;
      req.add(data);
      final resp = await req.close().timeout(const Duration(seconds: 120));
      final body = await resp.transform(utf8.decoder).join();
      final root = jsonDecode(body);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('图片上传失败（传图 HTTP ${resp.statusCode}）');
      }
      final code = root is Map ? (root['code'] as num?)?.toInt() ?? -1 : -1;
      if (code != 2000) {
        final message = root is Map ? (root['message'] ?? '').toString() : '';
        throw Exception(
          '图片上传失败（传图 $code${message.isEmpty ? '' : '：$message'}）',
        );
      }
    } finally {
      client.close(force: false);
    }

    // 3) CommitImageUpload
    final commitQuery = <String, String>{
      'Action': 'CommitImageUpload',
      'Version': _apiVersion,
      'ServiceId': cred.sid,
    };
    final commitPayload = utf8.encode(jsonEncode({'SessionKey': sessionKey}));
    final commitBody = await _send(
      _signedRequest('POST', commitQuery, commitPayload, cred),
      step: '提交',
      body: commitPayload,
    );
    final commitRoot = jsonDecode(utf8.decode(commitBody));
    _throwIfError(commitRoot, '提交');
    final result = commitRoot['Result'] as Map?;
    final results = result?['Results'] as List?;
    final info = results?.isNotEmpty == true
        ? Map<String, dynamic>.from(results!.first as Map)
        : <String, dynamic>{};
    final plugins = result?['PluginResult'] as List?;
    if (plugins?.isNotEmpty == true && plugins!.first is Map) {
      info.addAll(Map<String, dynamic>.from(plugins.first as Map));
    }
    final uri = (info['Uri'] ?? info['ImageUri'] ?? '').toString();
    if (uri.isEmpty) throw Exception('图片上传失败（提交）');
    return (
      uri,
      (info['ImageWidth'] as num?)?.toInt() ?? 0,
      (info['ImageHeight'] as num?)?.toInt() ?? 0,
      (info['ImageFormat'] as String?) ?? format,
    );
  }

  static void _throwIfError(dynamic root, String step) {
    if (root is! Map) return;
    final meta = root['ResponseMetadata'];
    final error = meta is Map ? meta['Error'] : null;
    if (error is Map) {
      final code = (error['Code'] ?? '?').toString();
      final message = (error['Message'] ?? '').toString();
      throw Exception(
        '图片上传失败（$step $code${message.isEmpty ? '' : '：$message'}）',
      );
    }
  }

  static _SignedReq _signedRequest(
    String method,
    Map<String, String> query,
    List<int>? body,
    _Cred cred,
  ) {
    final now = DateTime.now().toUtc().add(
      Duration(seconds: cred.clockOffsetSeconds),
    );
    final amzDate = _amzDate(now);
    final headers = <String, String>{
      'X-Amz-Date': amzDate,
      'x-amz-security-token': cred.token,
    };
    if (body != null) {
      headers['X-Amz-Content-Sha256'] = _sha256Hex(body);
    }
    headers['Authorization'] = _authorization(
      method: method,
      path: '/',
      query: query,
      headers: headers,
      accessKeyId: cred.ak,
      secretKey: cred.sk,
      amzDate: amzDate,
    );
    final canonical = _canonicalQuery(query);
    return _SignedReq(
      method: method,
      url: '$_gateway/?$canonical',
      headers: headers,
      body: body,
    );
  }

  static Future<Uint8List> _send(
    _SignedReq req, {
    required String step,
    List<int>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final r = await client.openUrl(req.method, Uri.parse(req.url));
      req.headers.forEach((k, v) => r.headers.set(k, v));
      r.headers.set('origin', _origin);
      r.headers.set(HttpHeaders.refererHeader, '$_origin/');
      r.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36',
      );
      if (body != null) {
        r.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        r.contentLength = body.length;
        r.add(body);
      }
      final resp = await r.close().timeout(const Duration(seconds: 40));
      final chunks = <int>[];
      await for (final chunk in resp) {
        chunks.addAll(chunk);
      }
      final bytes = Uint8List.fromList(chunks);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        try {
          final root = jsonDecode(utf8.decode(bytes));
          _throwIfError(root, step);
        } catch (e) {
          if (e is Exception && e.toString().contains('图片上传失败')) rethrow;
        }
        throw Exception('图片上传失败（$step HTTP ${resp.statusCode}）');
      }
      return bytes;
    } finally {
      client.close(force: false);
    }
  }

  // ---------- AWS4 / CRC32 / HEX ----------

  static String _amzDate(DateTime utc) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}'
        'T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
  }

  static String _encode(String s) {
    final out = StringBuffer();
    for (final b in utf8.encode(s)) {
      final c = String.fromCharCode(b);
      if (RegExp(r'^[A-Za-z0-9\-_.~]$').hasMatch(c)) {
        out.write(c);
      } else {
        out.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
      }
    }
    return out.toString();
  }

  static List<(String, String)> _sortedQuery(Map<String, String> query) {
    final list = query.entries
        .map((e) => (_encode(e.key), _encode(e.value)))
        .toList();
    list.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    return list;
  }

  static String _canonicalQuery(Map<String, String> query) =>
      _sortedQuery(query).map((e) => '${e.$1}=${e.$2}').join('&');

  static const Set<String> _unsignable = {
    'authorization',
    'content-type',
    'content-length',
    'user-agent',
    'presigned-expires',
    'expect',
    'x-amzn-trace-id',
  };

  static List<(String, String)> _signable(Map<String, String> headers) {
    final list = <(String, String)>[];
    headers.forEach((k, v) {
      final name = k.toLowerCase();
      if (name.startsWith('x-amz-') || !_unsignable.contains(name)) {
        list.add((name, v));
      }
    });
    list.sort((a, b) => a.$1.compareTo(b.$1));
    return list;
  }

  static String _authorization({
    required String method,
    required String path,
    required Map<String, String> query,
    required Map<String, String> headers,
    required String accessKeyId,
    required String secretKey,
    required String amzDate,
  }) {
    final day = amzDate.substring(0, 8);
    final scope = '$day/$_region/$_service/aws4_request';
    final signed = _signable(headers);
    final canonicalHeaders = signed
        .map((h) => '${h.$1}:${h.$2.trim().replaceAll(RegExp(r'\s+'), ' ')}\n')
        .join();
    final signedHeaders = signed.map((h) => h.$1).join(';');
    final bodyHash =
        headers.entries
            .where((e) => e.key.toLowerCase() == 'x-amz-content-sha256')
            .map((e) => e.value)
            .firstOrNull ??
        _sha256Hex(const []);
    final canonicalRequest = [
      method.toUpperCase(),
      path.isEmpty ? '/' : path,
      _canonicalQuery(query),
      canonicalHeaders,
      signedHeaders,
      bodyHash,
    ].join('\n');
    final toSign = [
      'AWS4-HMAC-SHA256',
      amzDate,
      scope,
      _sha256Hex(utf8.encode(canonicalRequest)),
    ].join('\n');
    final kDate = _hmac(utf8.encode('AWS4$secretKey'), day);
    final kRegion = _hmac(kDate, _region);
    final kService = _hmac(kRegion, _service);
    final kSigning = _hmac(kService, 'aws4_request');
    final signature = _hex(_hmac(kSigning, toSign));
    return 'AWS4-HMAC-SHA256 Credential=$accessKeyId/$scope, '
        'SignedHeaders=$signedHeaders, Signature=$signature';
  }

  static String _sha256Hex(List<int> data) => _hex(sha256.convert(data).bytes);

  static List<int> _hmac(List<int> key, String message) =>
      Hmac(sha256, key).convert(utf8.encode(message)).bytes;

  static String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static String _crc32Hex(Uint8List data) {
    var c = 0xFFFFFFFF;
    for (final b in data) {
      c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    final v = (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
    return v.toRadixString(16).padLeft(8, '0');
  }

  static final List<int> _crcTable = List<int>.generate(256, (i) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
    }
    return c;
  });
}

class _Cred {
  const _Cred({
    required this.ak,
    required this.sk,
    required this.token,
    required this.sid,
    required this.uid,
    required this.clockOffsetSeconds,
  });
  final String ak;
  final String sk;
  final String token;
  final String sid;
  final String uid;
  final int clockOffsetSeconds;
}

class _SignedReq {
  const _SignedReq({
    required this.method,
    required this.url,
    required this.headers,
    required this.body,
  });
  final String method;
  final String url;
  final Map<String, String> headers;
  final List<int>? body;
}

/// 表情包（对应 iOS EmoticonPack / Emoticons）：
/// 从抖音 App 表情资源接口拉 zip，解出 emoticon.plist 与 PNG，缓存到私有目录。
class EmoticonService {
  EmoticonService._();

  static final EmoticonService instance = EmoticonService._();

  final List<EmoticonItem> items = [];
  final Map<String, String> _paths = {};
  bool _loaded = false;
  Future<void>? _loading;

  bool get isLoaded => _loaded;

  /// 已知表情代码 → 本地文件路径（未加载时为空）
  String? pathOf(String code) => _paths[code];

  Future<void> loadIfNeeded() async {
    if (_loaded) return;
    _loading ??= _load();
    await _loading;
    _loading = null;
  }

  Future<void> _load() async {
    try {
      final support = await getApplicationSupportDirectory();
      final root = Directory('${support.path}/Emoticons');
      final marker = File('${root.path}/pack.json');
      if (await marker.exists()) {
        final map = jsonDecode(await marker.readAsString());
        _applyCached(map as Map<String, dynamic>, root);
        if (items.isNotEmpty) {
          _loaded = true;
          return;
        }
      }
      await _download(root);
      _loaded = true;
    } catch (_) {
      // 离线时忽略：表情面板为空，文字仍可发送
    }
  }

  void _applyCached(Map<String, dynamic> map, Directory root) {
    items.clear();
    _paths.clear();
    final list = map['entries'];
    if (list is List) {
      for (final e in list) {
        if (e is! Map) continue;
        final code = (e['code'] ?? '').toString();
        final file = (e['file'] ?? '').toString();
        final listed = e['listed'] != false;
        if (code.isEmpty || file.isEmpty) continue;
        final path = '${root.path}/$file';
        if (!File(path).existsSync()) continue;
        _paths[code] = path;
        if (listed) {
          items.add(EmoticonItem(code: code, path: path));
        }
      }
    }
  }

  Future<void> _download(Directory root) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final api = Uri.parse(
        'https://aweme.snssdk.com/aweme/v1/im/resources/emoji/?aid=1128&app_name=aweme&device_platform=iphone&version_code=416000',
      );
      final req = await client.getUrl(api);
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Aweme 41.6.0 rv:416000 (iPhone; iOS 26.0; zh_CN) Cronet',
      );
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final meta = jsonDecode(await resp.transform(utf8.decoder).join());
      final pack = meta is Map ? meta['ios_emoji_resource'] : null;
      if (pack is! Map) return;
      final id = (pack['id'] ?? '').toString();
      final url = (pack['resource_url'] ?? '').toString();
      if (url.isEmpty) return;
      final zipReq = await client.getUrl(Uri.parse(url));
      zipReq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      final zipResp = await zipReq.close().timeout(const Duration(seconds: 60));
      final zipBytes = <int>[];
      await for (final chunk in zipResp) {
        zipBytes.addAll(chunk);
      }
      final unpacked = _unpack(Uint8List.fromList(zipBytes), id, root);
      if (unpacked != null) {
        final marker = File('${root.path}/pack.json');
        await marker.writeAsString(jsonEncode(unpacked));
        _applyCached(unpacked, root);
      }
    } finally {
      client.close(force: false);
    }
  }

  /// 解 zip（不压缩 store / deflate）并解析 emoticon.plist。
  Map<String, dynamic>? _unpack(Uint8List zip, String id, Directory root) {
    final files = _readZip(zip);
    if (files.isEmpty) return null;
    final plist = files['emoticon.plist'];
    if (plist == null) return null;
    final xml = utf8.decode(plist, allowMalformed: true);
    final entries = <(String, String, bool)>[];
    // 每个表情是 <dict> 内的 desc / hide / image / visible_appid。只取不含嵌套 <dict> 的内层块。
    final dictRe = RegExp(r'<dict>((?:(?!<dict>).)*?)</dict>', dotAll: true);
    final descRe = RegExp(
      r'<key>desc</key>\s*<string>(.*?)</string>',
      dotAll: true,
    );
    final imageRe = RegExp(
      r'<key>image</key>\s*<string>(.*?)</string>',
      dotAll: true,
    );
    final hideRe = RegExp(r'<key>hide</key>\s*<true/>');
    final timeRe = RegExp(r'<key>time_limited</key>\s*<true/>');
    final appidRe = RegExp(
      r'<key>visible_appid</key>\s*<array>(.*?)</array>',
      dotAll: true,
    );
    int idx = 0;
    for (final m in dictRe.allMatches(xml)) {
      final body = m.group(1) ?? '';
      final desc = descRe.firstMatch(body)?.group(1);
      final image = imageRe.firstMatch(body)?.group(1);
      if (desc == null || image == null) continue;
      final hidden = hideRe.hasMatch(body);
      final listed =
          !hidden ||
          (!timeRe.hasMatch(body) &&
              (appidRe.firstMatch(body)?.group(1)?.trim().isEmpty ?? true));
      final code = '[$desc]';
      final key = 'Emoticons.bundle/$image@3x.png';
      final png = files[key] ?? files['Emoticons.bundle/$image@2x.png'];
      if (png == null) continue;
      final safeName = 'e_${idx++}.png';
      entries.add((code, safeName, listed));
      files[safeName] = png;
    }
    if (entries.isEmpty) return null;
    final dir = Directory('${root.path}/$id');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    for (final e in entries) {
      final bytes = files[e.$2];
      if (bytes == null) continue;
      File('${dir.path}/${e.$2}').writeAsBytesSync(bytes);
    }
    final outFiles = [for (final e in entries) e.$2];
    return {
      'id': id,
      'entries': [
        for (var i = 0; i < entries.length; i++)
          {
            'code': entries[i].$1,
            'file': '$id/${outFiles[i]}',
            'listed': entries[i].$3,
          },
      ],
    };
  }

  static Map<String, Uint8List> _readZip(Uint8List zip) {
    final out = <String, Uint8List>{};
    if (zip.length < 22) return out;
    int u16(int i) => i + 2 <= zip.length ? zip[i] | (zip[i + 1] << 8) : -1;
    int u32(int i) => i + 4 <= zip.length
        ? zip[i] | (zip[i + 1] << 8) | (zip[i + 2] << 16) | (zip[i + 3] << 24)
        : -1;
    var eocd = -1;
    final stop = (zip.length - 65557).clamp(0, zip.length - 22);
    for (var i = zip.length - 22; i >= stop; i--) {
      if (u32(i) == 0x06054b50) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) return out;
    final count = u16(eocd + 10);
    var at = u32(eocd + 16);
    if (count < 0 || at < 0) return out;
    for (var n = 0; n < count; n++) {
      if (u32(at) != 0x02014b50) break;
      final method = u16(at + 10);
      final packed = u32(at + 20);
      final size = u32(at + 24);
      final nameLen = u16(at + 28);
      final extraLen = u16(at + 30);
      final noteLen = u16(at + 32);
      final off = u32(at + 42);
      if (nameLen < 0 || packed < 0 || size < 0 || off < 0) break;
      final name = utf8.decode(
        zip.sublist(at + 46, at + 46 + nameLen),
        allowMalformed: true,
      );
      at += 46 + nameLen + extraLen + noteLen;
      if (size > 4 << 20) continue;
      if (off + 30 > zip.length || u32(off) != 0x04034b50) continue;
      final nLen = u16(off + 26);
      final xLen = u16(off + 28);
      final start = off + 30 + nLen + xLen;
      if (start + packed > zip.length) continue;
      final body = zip.sublist(start, start + packed);
      if (method == 0) {
        out[name] = Uint8List.fromList(body);
      } else if (method == 8) {
        try {
          final decoded = ZLibDecoder(raw: true).convert(body);
          if (decoded.length == size) out[name] = Uint8List.fromList(decoded);
        } catch (_) {}
      }
    }
    return out;
  }
}

class EmoticonItem {
  const EmoticonItem({required this.code, required this.path});
  final String code;
  final String path;
}
