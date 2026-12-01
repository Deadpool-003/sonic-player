import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'theme_manager.dart';

class AppUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String releaseNotes;
  final String apkDownloadUrl;
  final int totalBytes;

  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseNotes,
    required this.apkDownloadUrl,
    required this.totalBytes,
  });
}

class UpdateManager {
  static final UpdateManager instance = UpdateManager._internal();
  UpdateManager._internal();

  static const String githubOwner = 'Deadpool-003';
  static const String githubRepo = 'sonic-player';

  static const MethodChannel _channel =
      MethodChannel('com.sonic.musicplayer/updater');

  final ValueNotifier<AppUpdateInfo?> availableUpdate = ValueNotifier(null);
  final ValueNotifier<bool> isChecking = ValueNotifier(false);

  DateTime? _lastCheckTime;
  String? _promptedVersionThisSession;

  /// Checks GitHub Releases on launch & resume; pops up dialog automatically when newer
  Future<void> checkForUpdates(
    BuildContext context, {
    bool manual = false,
  }) async {
    if (!Platform.isAndroid || isChecking.value) return;
    if (!manual &&
        _lastCheckTime != null &&
        DateTime.now().difference(_lastCheckTime!).inMinutes < 10) {
      return;
    }

    isChecking.value = true;
    _lastCheckTime = DateTime.now();

    try {
      if (!manual) {
        await Future.delayed(const Duration(milliseconds: 1200));
      }

      final info = await fetchAvailableUpdate();
      availableUpdate.value = info;

      if (!context.mounted) return;

      if (info != null) {
        if (manual || _promptedVersionThisSession != info.latestVersion) {
          _promptedVersionThisSession = info.latestVersion;
          await showUpdateDialog(context, info);
        }
      } else if (manual) {
        final pkg = await PackageInfo.fromPlatform();
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Sonic v${pkg.version} is up to date!'),
              duration: const Duration(seconds: 2),
            ),
          );
      }
    } finally {
      isChecking.value = false;
    }
  }

  Future<AppUpdateInfo?> fetchAvailableUpdate() async {
    try {
      final pkg = await PackageInfo.fromPlatform();
      final current = pkg.version;

      // Query /releases list (avoids GitHub /releases/latest 60s CDN cache & catches all tags)
      final uri = Uri.parse(
        'https://api.github.com/repos/$githubOwner/$githubRepo/releases?per_page=10',
      );
      final res = await http.get(
        uri,
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'SonicPlayer-Updater-3.0',
          'Cache-Control': 'no-cache',
        },
      ).timeout(const Duration(seconds: 10));

      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return null;

      AppUpdateInfo? bestCandidate;

      for (final rel in decoded) {
        if (rel is! Map) continue;
        if (rel['draft'] == true) continue;

        final tag = (rel['tag_name'] as String? ?? '').trim();
        final latest = tag.replaceFirst(RegExp(r'^[vV\.]+'), '');
        if (latest.isEmpty || !_isNewer(latest, current)) continue;

        final assets = (rel['assets'] as List?) ?? [];
        String? apkUrl;
        int apkSize = 0;
        for (final a in assets) {
          if (a is! Map) continue;
          final name = (a['name'] as String? ?? '').toLowerCase();
          if (name.endsWith('.apk')) {
            apkUrl = a['browser_download_url'] as String?;
            apkSize = (a['size'] as int?) ?? 0;
            break;
          }
        }
        if (apkUrl == null || apkUrl.isEmpty) continue;

        if (bestCandidate == null ||
            _isNewer(latest, bestCandidate.latestVersion)) {
          final notes =
              (rel['body'] as String? ?? 'New features and improvements.')
                  .trim();
          bestCandidate = AppUpdateInfo(
            currentVersion: current,
            latestVersion: latest,
            releaseNotes:
                notes.isEmpty ? 'New features and improvements.' : notes,
            apkDownloadUrl: apkUrl,
            totalBytes: apkSize,
          );
        }
      }

      return bestCandidate;
    } catch (_) {
      return null;
    }
  }

  bool _isNewer(String remote, String local) {
    final rParts = remote
        .split('+')
        .first
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final lParts = local
        .split('+')
        .first
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final maxLen = rParts.length > lParts.length ? rParts.length : lParts.length;
    for (int i = 0; i < maxLen; i++) {
      final r = i < rParts.length ? rParts[i] : 0;
      final l = i < lParts.length ? lParts[i] : 0;
      if (r != l) return r > l;
    }
    return false;
  }

  Future<void> showUpdateDialog(
    BuildContext context,
    AppUpdateInfo info,
  ) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SonicUpdateDialog(info: info),
    );
  }

  Future<bool> canInstallPackages() async {
    return (await _channel.invokeMethod<bool>('canInstallPackages')) ?? true;
  }

  Future<void> openInstallSettings() async {
    await _channel.invokeMethod('openInstallSettings');
  }

  Future<void> installApk(String filePath) async {
    await _channel.invokeMethod('installApk', {'path': filePath});
  }
}

class _SonicUpdateDialog extends StatefulWidget {
  final AppUpdateInfo info;
  const _SonicUpdateDialog({required this.info});

  @override
  State<_SonicUpdateDialog> createState() => _SonicUpdateDialogState();
}

class _SonicUpdateDialogState extends State<_SonicUpdateDialog> {
  bool _downloading = false;
  double _progress = 0.0;
  String _status = '';
  String? _error;

  Future<void> _startUpdate() async {
    setState(() {
      _downloading = true;
      _error = null;
      _status = 'Checking install permission...';
    });

    try {
      final allowed = await UpdateManager.instance.canInstallPackages();
      if (!allowed) {
        await UpdateManager.instance.openInstallSettings();
        if (!mounted) return;
        setState(() {
          _downloading = false;
          _status =
              'Enable "Allow from this source" for Sonic, then tap Update Now again.';
        });
        return;
      }

      setState(
        () => _status = 'Downloading Sonic v${widget.info.latestVersion}...',
      );

      final client = http.Client();
      try {
        final req = http.Request('GET', Uri.parse(widget.info.apkDownloadUrl));
        final streamed = await client.send(req);
        if (streamed.statusCode != 200) {
          throw Exception('Download failed (HTTP ${streamed.statusCode})');
        }

        final total = streamed.contentLength ?? widget.info.totalBytes;
        final dir = await getTemporaryDirectory();
        final file =
            File('${dir.path}/sonic_update_${widget.info.latestVersion}.apk');
        final sink = file.openWrite();

        int received = 0;
        await for (final chunk in streamed.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (mounted && total > 0) {
            final mbRec = (received / (1024 * 1024)).toStringAsFixed(1);
            final mbTot = (total / (1024 * 1024)).toStringAsFixed(1);
            setState(() {
              _progress = (received / total).clamp(0.0, 1.0);
              _status = 'Downloading $mbRec / $mbTot MB';
            });
          }
        }
        await sink.close();

        if (!mounted) return;
        setState(() => _status = 'Opening installer...');
        await UpdateManager.instance.installApk(file.path);
        if (mounted) Navigator.pop(context);
      } finally {
        client.close();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.instance.palette;

    return AlertDialog(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(p.isRetro ? 0 : 20),
        side: BorderSide(
          color: p.isRetro ? p.accent : Colors.white.withValues(alpha: 0.14),
          width: p.isRetro ? 2 : 1,
        ),
      ),
      title: Row(
        children: [
          Icon(Icons.system_update_rounded, color: p.accent, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Update Available', style: p.heading(19)),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
            ),
            child: Text(
              'v${widget.info.currentVersion}  →  v${widget.info.latestVersion}',
              style: p.label(11, color: p.accent),
            ),
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: SingleChildScrollView(
              child: Text(
                widget.info.releaseNotes,
                style: p.body(13, color: p.textSecondary, height: 1.45),
              ),
            ),
          ),
          if (_downloading) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: _progress > 0 ? _progress : null,
              minHeight: 5,
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              valueColor: AlwaysStoppedAnimation<Color>(p.accent),
            ),
            const SizedBox(height: 8),
            Text(_status, style: p.body(11.5, color: p.textSecondary)),
          ] else if (_status.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(_status, style: p.body(12, color: p.accent)),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: p.body(12, color: Colors.redAccent)),
          ],
        ],
      ),
      actions: [
        if (!_downloading)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Later', style: p.label(12.5, color: p.textSecondary)),
          ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: p.accent,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
            ),
          ),
          onPressed: _downloading ? null : _startUpdate,
          child: Text(
            _downloading ? 'Updating...' : 'Update Now',
            style: p.label(12.5, color: Colors.black),
          ),
        ),
      ],
    );
  }
}
