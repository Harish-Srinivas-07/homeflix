import 'dart:convert';
import 'dart:io';

/// Simple CLI probe to test Homeflix Worker TMDB search (and optional IMDb ID).
/// Reads `WORKER_BASE_URL` from the environment and `ADMIN_TOKEN` from the
/// environment or `worker/.dev.vars` so no secrets live in this file.
///
/// Usage:
///   WORKER_BASE_URL=https://... dart run tool/tmdb_probe.dart "ramayana 2026"
///   WORKER_BASE_URL=https://... dart run tool/tmdb_probe.dart tt31390406
Future<String?> _loadWorkerUrl() async {
  final fromEnv = Platform.environment['WORKER_BASE_URL']?.trim();
  if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;
  return null;
}

Future<String?> _loadAdminToken() async {
  final fromEnv = Platform.environment['ADMIN_TOKEN']?.trim();
  if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;

  final devVarsFile = File('worker/.dev.vars');
  if (!await devVarsFile.exists()) return null;
  for (final line in await devVarsFile.readAsLines()) {
    if (line.startsWith('ADMIN_TOKEN=')) {
      final value = line.substring('ADMIN_TOKEN='.length).trim();
      if (value.isNotEmpty) return value;
    }
  }
  return null;
}

Future<void> main(List<String> args) async {
  final queries = args.isNotEmpty
      ? args
      : ['ramayanan 2026', 'ramayana 2026', 'ramayana', 'tt31390406'];

  final rawWorkerUrl = await _loadWorkerUrl();
  if (rawWorkerUrl == null || rawWorkerUrl.isEmpty) {
    stderr.writeln('Set WORKER_BASE_URL environment variable before running.');
    exitCode = 1;
    return;
  }
  final workerUrl = rawWorkerUrl.replaceAll(RegExp(r'/+$'), '');

  final adminToken = await _loadAdminToken();
  if (adminToken == null || adminToken.isEmpty) {
    stderr.writeln('Could not read ADMIN_TOKEN from env or worker/.dev.vars');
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
