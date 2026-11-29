import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'playback.dart';

class LibraryApi {
  final storage = const FlutterSecureStorage();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  String base = '', token = '';
  Future<void> restore() async {
    base = await storage.read(key: 'server') ?? '';
    token = await storage.read(key: 'token') ?? '';
  }

  Future<void> persist() async {
    await storage.write(key: 'server', value: base);
    await storage.write(key: 'token', value: token);
  }

  Uri endpoint(String path, [Map<String, String>? query]) {
    final u = Uri.parse(base);
    if (!(u.scheme == 'https' ||
            (u.scheme == 'http' &&
                ['localhost', '127.0.0.1', '::1'].contains(u.host))) ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty) {
      throw const FormatException('遠端連線請使用 HTTPS 網址');
    }
    return u.replace(
      path: u.path.replaceFirst(RegExp(r'/$'), '') + path,
      queryParameters: query,
    );
  }

  Future<dynamic> request(String path, [RowData? body]) async {
    final req = await client.openUrl(
      body == null ? 'GET' : 'POST',
      endpoint(path),
    );
    req.followRedirects = false;
    req.headers.set('Authorization', 'Bearer $token');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final response = await req.close();
    final data = jsonDecode(await utf8.decoder.bind(response).join());
    if (response.statusCode != 200) {
      throw HttpException(data['error'] ?? 'HTTP ${response.statusCode}');
    }
    return data;
  }
}
