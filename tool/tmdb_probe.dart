import 'dart:convert';
import 'dart:io';

/// Simple CLI probe to test Homeflix Worker TMDB search (and optional IMDb ID).
/// Reads `workerBaseUrl` from `lib/env.dart` and `ADMIN_TOKEN` from `worker/.dev.vars`
/// at runtime so no secrets are stored in this file.
///
/// Usage:
///   dart run tool/tmdb_probe.dart "ramayanan 2026"
///   dart run tool/tmdb_probe.dart tt31390406
Future<void> main(List<String> args) async {
  final queries = args.isNotEmpty
      ? args
      : ['ramayanan 2026', 'ramayana 2026', 'ramayana', 'tt31390406'];

  final envDart = await File('lib/env.dart').readAsString();
  final baseUrlMatch =
      RegExp(r"workerBaseUrl\s*=\s*'([^']+)'").firstMatch(envDart);
  if (baseUrlMatch == null) {
    stderr.writeln('Could not read workerBaseUrl from lib/env.dart');
    exitCode = 1;
    return;
  }
  final workerUrl = baseUrlMatch.group(1)!.replaceAll(RegExp(r'/+$'), '');

  final devVars = await File('worker/.dev.vars').readAsLines();
  String? adminToken;
  for (final line in devVars) {
    if (line.startsWith('ADMIN_TOKEN=')) {
      adminToken = line.substring('ADMIN_TOKEN='.length).trim();
      break;
    }
  }
  if (adminToken == null || adminToken.isEmpty) {
    stderr.writeln('Could not read ADMIN_TOKEN from worker/.dev.vars');
    exitCode = 1;
    return;
  }

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    for (final q in queries) {
      final uri = Uri.parse(
        '$workerUrl/admin/tmdb/search?q=${Uri.encodeQueryComponent(q)}',
      );
      stdout.writeln('\n=== Query: "$q" ===');
      try {
        final req = await client.getUrl(uri);
        req.headers.set('Authorization', 'Bearer $adminToken');
        req.headers.set('Accept', 'application/json');
        final res = await req.close().timeout(const Duration(seconds: 20));
        final body = await res.transform(utf8.decoder).join();
        stdout.writeln('HTTP ${res.statusCode}');
        if (res.statusCode != 200) {
          stdout.writeln(body);
          continue;
        }
        final decoded = jsonDecode(body) as Map<String, dynamic>;
        final results = (decoded['results'] as List?) ?? const [];
        stdout.writeln('Results: ${results.length}');
        for (final item in results.take(5)) {
          final m = item as Map<String, dynamic>;
          stdout.writeln(
            '  - [${m['kind']}] ${m['title']} (${m['year'] ?? 'n/a'}) '
            'tmdb_id=${m['tmdb_id']} poster=${m['poster_url'] != null}',
          );
        }
      } catch (e) {
        stdout.writeln('ERROR: $e');
      }
    }
  } finally {
    client.close();
  }
}
