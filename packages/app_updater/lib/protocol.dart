import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart'
    show Ed25519, Signature, SimplePublicKey, KeyPairType;
import 'package:http/http.dart' as http;

enum Feed { auto, cnb, github }

enum Channel { release, beta }

class UpdateSpec {
  const UpdateSpec(this.app, this.repository, this.publicKey);
  final String app, repository, publicKey;
  String base(Feed source) => source == Feed.github
      ? 'https://github.com/$repository/releases/download/'
      : 'https://cnb.cool/$repository/-/releases/download/';
  Uri manifest(Feed source, Channel channel) =>
      Uri.parse('${base(source)}${channel.name}/latest.json');
}

class Release {
  Release._(
    this.code,
    this.minimum,
    this.version,
    this.notes,
    this.digest,
    this.size,
    this.urls,
    this.raw,
    this.signature,
  );
  final int code, minimum, size;
  final String version, notes, digest, signature;
  final Map<Feed, Uri> urls;
  final List<int> raw;
  static Future<Release> verify(
    UpdateSpec spec,
    Channel channel,
    List<int> data,
    String encoded,
  ) async {
    final key = SimplePublicKey(
      base64Decode(spec.publicKey),
      type: KeyPairType.ed25519,
    );
    final signature = Signature(base64Decode(encoded.trim()), publicKey: key);
    if (!await Ed25519().verify(data, signature: signature)) {
      throw const FormatException('版本清单签名无效');
    }
    final m = jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
    final code = m['versionCode'] as int,
        minimum = m['minVersionCode'] as int,
        size = m['size'] as int;
    final hash = m['sha256'] as String;
    if (m['app'] != spec.app ||
        m['channel'] != channel.name ||
        code <= 0 ||
        minimum < 0 ||
        minimum > code ||
        size <= 0 ||
        size > 536870912 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('清单与应用或更新通道不匹配');
    }
    final urls = <Feed, Uri>{};
    for (final item in m['downloads'] as List) {
      final src = Feed.values.byName((item['name'] as String).toLowerCase());
      final url = Uri.parse(item['url'] as String);
      if (src == Feed.auto ||
          !url.toString().startsWith(spec.base(src)) ||
          !url.path.endsWith('.apk') ||
          url.hasQuery ||
          url.hasFragment) {
        throw const FormatException('安装包地址不正确');
      }
      urls[src] = url;
    }
    if (urls.isEmpty) throw const FormatException('缺少下载地址');
    return Release._(
      code,
      minimum,
      m['version'] as String,
      m['changelog'] as String,
      hash,
      size,
      urls,
      data,
      encoded,
    );
  }
}

class UpdateClient {
  UpdateClient(this.spec, this.client);
  final UpdateSpec spec;
  final http.Client client;
  List<Feed> order(Feed source) =>
      source == Feed.github ? [Feed.github, Feed.cnb] : [Feed.cnb, Feed.github];
  Future<List<int>> _small(Uri uri) async {
    final res = await client.send(http.Request('GET', uri));
    if (res.statusCode != 200) {
      await res.stream.listen(null).cancel();
      throw const HttpException('无法取得清单');
    }
    final data = <int>[];
    await for (final part in res.stream) {
      if (data.length + part.length > 131072) {
        throw const FormatException('清单过大');
      }
      data.addAll(part);
    }
    return data;
  }

  Future<Release> latest(Channel channel, Feed source, {int floor = 0}) async {
    Future<Release> read(Feed s) async {
      final url = spec.manifest(s, channel);
      final files = await Future.wait([
        _small(url),
        _small(Uri.parse('$url.sig')),
      ]).timeout(const Duration(seconds: 9));
      final r = await Release.verify(
        spec,
        channel,
        files.first,
        ascii.decode(files.last),
      );
      if (r.code < floor) throw const FormatException('更新源版本落后');
      return r;
    }

    if (source != Feed.auto) {
      try {
        return await read(source);
      } catch (_) {
        return read(order(source).last);
      }
    }
    // A mirror may be one release behind. Never prefer it solely for speed.
    final results = await Future.wait(
      order(source).map((s) async {
        try {
          return await read(s);
        } catch (_) {
          return null;
        }
      }),
    );
    final valid = results.whereType<Release>().toList()
      ..sort((a, b) => b.code.compareTo(a.code));
    if (valid.isEmpty) throw const FormatException('未能从更新源取得有效的签名清单');
    return valid.first;
  }

  Future<bool> matches(File file, Release r) async =>
      await file.exists() &&
      await file.length() == r.size &&
      (await sha256.bind(file.openRead()).first).toString() == r.digest;
  Future<File> download(
    Release r,
    Feed source,
    Directory dir,
    void Function(int, Feed) progress, {
    Future<bool> Function()? allowed,
  }) async {
    final file = File('${dir.path}/${r.digest}.apk');
    if (await matches(file, r)) return file;
    final part = File('${file.path}.part');
    for (final s in order(source)) {
      final url = r.urls[s];
      if (url == null) continue;
      for (var retry = 0; retry < 2; retry++) {
        if (allowed != null && !await allowed()) throw const WifiPaused();
        var offset = await part.exists() ? await part.length() : 0;
        if (offset >= r.size) {
          if (await matches(part, r)) return part.rename(file.path);
          await part.delete();
          offset = 0;
        }
        try {
          final req = http.Request('GET', url)
            ..headers['Accept-Encoding'] = 'identity';
          if (offset > 0) req.headers['Range'] = 'bytes=$offset-';
          final res = await client
              .send(req)
              .timeout(const Duration(seconds: 20));
          if (res.statusCode == 200) {
            offset = 0;
          } else if (res.statusCode != 206 ||
              res.headers['content-range'] !=
                  'bytes $offset-${r.size - 1}/${r.size}') {
            await res.stream.listen(null).cancel();
            if ((res.statusCode == 416 || res.statusCode == 206) &&
                offset > 0) {
              await part.delete();
              continue;
            }
            break;
          }
          final resumed = offset > 0;
          final sink = part.openWrite(
            mode: resumed ? FileMode.append : FileMode.write,
          );
          final watch = Stopwatch()..start();
          try {
            await for (final chunk in res.stream.timeout(
              const Duration(seconds: 25),
            )) {
              if (watch.elapsedMilliseconds >= 450) {
                if (allowed != null && !await allowed()) {
                  throw const WifiPaused();
                }
                progress(offset, s);
                watch.reset();
              }
              offset += chunk.length;
              if (offset > r.size) throw const FormatException('文件过大');
              sink.add(chunk);
            }
          } finally {
            await sink.close();
          }
          progress(offset, s);
          if (await matches(part, r)) return part.rename(file.path);
          if (offset >= r.size) {
            await part.delete();
            if (resumed) continue;
          }
          break;
        } on WifiPaused {
          rethrow;
        } catch (_) {
          break;
        }
      }
    }
    throw const HttpException('下载中断或文件校验失败，请重试');
  }
}

class WifiPaused implements Exception {
  const WifiPaused();
}
