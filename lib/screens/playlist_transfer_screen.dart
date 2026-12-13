import 'package:url_launcher/url_launcher.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:convert';
import '../services/search_precision.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/audio_manager.dart';
import '../services/playlist_transfer_service.dart';
import '../services/theme_manager.dart';
import '../widgets/retro_widgets.dart';

class PlaylistTransferScreen extends StatefulWidget {
  const PlaylistTransferScreen({super.key});

  @override
  State<PlaylistTransferScreen> createState() => _PlaylistTransferScreenState();
}

class _PlaylistTransferScreenState extends State<PlaylistTransferScreen> {
  final PlaylistTransferService _transfer = PlaylistTransferService();
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _listNameController = TextEditingController();
  final TextEditingController _listBodyController = TextEditingController();
  final TextEditingController _backupJsonController = TextEditingController();

  int _tab = 0; // 0: Link Import, 1: Text List, 2: Backup & Restore
  bool _isBusy = false;
  String? _statusText;
  double _importProgress = 0.0;

  Future<void> _openExportify() async {
    final uri = Uri.parse('https://exportify.net/');
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _importSpotifyCsvFile() async {
    if (_isBusy) return;
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['csv', 'txt'],
      );
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      final rawContent = utf8.decode(bytes, allowMalformed: true);
      if (rawContent.trim().isEmpty) return;

      final cleanName = picked.name
          .replaceAll(RegExp(r'\.(csv|txt)$', caseSensitive: false), '')
          .replaceAll('_', ' ')
          .trim();

      setState(() {
        _listNameController.text =
            cleanName.isEmpty ? 'Spotify Import' : cleanName;
        _listBodyController.text = rawContent;
        _tab = 1;
      });

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Loaded "$cleanName" — tap Build Playlist to import all songs',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not read CSV file: $e')),
      );
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    _listNameController.dispose();
    _listBodyController.dispose();
    _backupJsonController.dispose();
    super.dispose();
  }

  Future<void> _pasteLinkFromClipboard() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim();
    if (text != null && text.isNotEmpty) {
      setState(() => _urlController.text = text);
    }
  }

  Future<void> _importFromLink() async {
    final url = _urlController.text.trim();
    if (url.isEmpty || _isBusy) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _isBusy = true;
      _importProgress = 0.05;
      _statusText = 'Fetching playlist metadata...';
    });

    try {
      final external = await _transfer.fetchFromUrl(url);
      if (!mounted) return;

      final isDirect = external.directTracks != null;
      final result = await _transfer.importIntoSonic(
        external,
        AudioManager.instance.musicService,
        onProgress: (done, total, title) {
          if (!mounted) return;
          setState(() {
            _importProgress = (done / total).clamp(0.05, 1.0);
            _statusText = isDirect
                ? 'Saving $done/$total: $title'
                : 'Matching $done/$total: $title';
          });
        },
      );

      if (!mounted) return;
      _urlController.clear();
      setState(() {
        _statusText =
            'Imported "${result.playlistName}" from ${external.source} (${result.matchedCount}/${result.totalRequested} tracks added).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusText = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _importFromText() async {
    if (_isBusy) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _isBusy = true;
      _importProgress = 0.05;
      _statusText = 'Reading track list...';
    });

    try {
      final external = _transfer.parseTextList(
        _listNameController.text,
        _listBodyController.text,
      );
      final result = await _transfer.importIntoSonic(
        external,
        AudioManager.instance.musicService,
        onProgress: (done, total, title) {
          if (!mounted) return;
          setState(() {
            _importProgress = (done / total).clamp(0.05, 1.0);
            _statusText = 'Matching $done/$total: $title';
          });
        },
      );

      if (!mounted) return;
      _listBodyController.clear();
      setState(() {
        _statusText =
            'Created "${result.playlistName}" (${result.matchedCount}/${result.totalRequested} tracks added).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusText = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _exportBackup() async {
    final json = _transfer.buildBackupJson();
    await Clipboard.setData(ClipboardData(text: json));
    final path = await _transfer.saveBackupFile();
    if (!mounted) return;
    setState(() {
      _statusText =
          'Backup copied to clipboard & saved locally ($path). Paste it into Notes or Drive to keep it safe.';
    });
  }

  Future<void> _restoreBackup({bool fromSavedFile = false}) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _statusText = 'Restoring backup...';
    });

    try {
      String? payload = _backupJsonController.text.trim();
      if (fromSavedFile) {
        payload = await _transfer.readSavedBackupFile();
        if (payload == null) {
          throw Exception('No local backup file found on this device yet.');
        }
      } else if (payload.isEmpty) {
        final clip = await Clipboard.getData(Clipboard.kTextPlain);
        payload = clip?.text?.trim() ?? '';
      }

      if (payload.isEmpty) {
        throw Exception(
          'Paste a Sonic backup JSON first (or copy it to clipboard).',
        );
      }

      final res = await _transfer.restoreFromBackupJson(payload);
      if (!mounted) return;
      _backupJsonController.clear();
      setState(() {
        _statusText =
            'Restored ${res.playlistsRestored} playlists and ${res.tracksRestored} tracks.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusText = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeManager.instance,
      builder: (context, _) {
        final p = ThemeManager.instance.palette;

        return Scaffold(
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: Text(
              p.isRetro ? 'PLAYLIST TRANSFER' : 'Backup & Import',
              style: p.heading(20),
            ),
          ),
          body: SonicThemeBackdrop(
            background: p.background,
            primaryGlow: p.dynamicSurface,
            secondaryGlow: p.dynamicSecondary,
            isVibrant: p.isVibrant,
            child: Stack(
              children: [
                ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: p.box(
                        color: p.surface,
                        radius: p.isRetro ? 0 : 999,
                        glass: true,
                      ),
                      child: Row(
                        children: [
                          _ModePill(
                            label: 'Link Import',
                            selected: _tab == 0,
                            p: p,
                            onTap: () => setState(() => _tab = 0),
                          ),
                          _ModePill(
                            label: 'Text List',
                            selected: _tab == 1,
                            p: p,
                            onTap: () => setState(() => _tab = 1),
                          ),
                          _ModePill(
                            label: 'Backup',
                            selected: _tab == 2,
                            p: p,
                            onTap: () => setState(() => _tab = 2),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    if (_tab == 0) _buildLinkImportTab(p),
                    if (_tab == 1) _buildTextListTab(p),
                    if (_tab == 2) _buildBackupTab(p),

                    if (_isBusy) ...[
                      const SizedBox(height: 18),
                      LinearProgressIndicator(
                        value: _importProgress > 0.05 ? _importProgress : null,
                        minHeight: 4,
                        backgroundColor: Colors.white.withValues(alpha: 0.14),
                        valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                      ),
                    ],

                    if (_statusText != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: p.box(
                          color: p.surface,
                          radius: 14,
                          highlightBorder: true,
                          glass: true,
                        ),
                        child: Text(
                          _statusText!,
                          style: p.body(13, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ],
                ),
                if (p.isRetro) const RetroScanlinesOverlay(opacity: 0.08),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLinkImportTab(SonicThemePalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Import from YT Music, Spotify or Apple Music', style: p.heading(17)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _SourceBadge(label: 'YouTube Music', icon: Icons.play_circle_fill_rounded, p: p),
            _SourceBadge(label: 'Spotify', icon: Icons.graphic_eq_rounded, p: p),
            _SourceBadge(label: 'Apple Music', icon: Icons.music_note_rounded, p: p),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Paste any public or unlisted playlist link. YouTube Music & YouTube playlists import instantly with exact tracks.',
          style: p.body(12.5, color: p.textSecondary),
        ),
                  const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: p.box(
              color: p.accent.withValues(alpha: 0.10),
              radius: 14,
              highlightBorder: true,
              glass: true,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SPOTIFY 100+ / 300+ SONGS (UNLIMITED)',
                  style: p.label(10.5, color: p.accent),
                ),
                const SizedBox(height: 5),
                Text(
                  'Spotify caps public web links at 100 tracks. Export your playlist CSV on Exportify (10 sec) and pick the file here to import 300–2,000 songs.',
                  style: p.body(12, color: p.textSecondary, height: 1.4),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _openExportify,
                        icon: Icon(Icons.open_in_new_rounded, size: 16, color: p.accent),
                        label: Text('1. Exportify', style: p.label(11, color: p.accent)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          foregroundColor: Colors.black,
                        ),
                        onPressed: _isBusy ? null : _importSpotifyCsvFile,
                        icon: const Icon(Icons.upload_file_rounded, size: 16),
                        label: Text('2. Pick CSV', style: p.label(11, color: Colors.black)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
          decoration: p.box(color: p.surface, radius: 14, glass: true),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _urlController,
                  style: p.body(14),
                  cursorColor: p.accent,
                  decoration: InputDecoration(
                    hintText: 'https://music.youtube.com/playlist?list=...',
                    hintStyle:
                        p.body(13, color: p.textSecondary.withValues(alpha: 0.6)),
                    border: InputBorder.none,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Paste link',
                icon: Icon(Icons.content_paste_rounded, color: p.accent, size: 20),
                onPressed: _isBusy ? null : _pasteLinkFromClipboard,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
              ),
            ),
            onPressed: _isBusy ? null : _importFromLink,
            icon: const Icon(Icons.playlist_add_check_rounded),
            label: Text(
              _isBusy ? 'Importing...' : 'Import Playlist',
              style: p.label(13, color: Colors.black),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTextListTab(SonicThemePalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Paste Tracklist (Works for Private Playlists)', style: p.heading(17)),
        const SizedBox(height: 6),
        Text(
          'Enter one song per line (e.g. "Starboy - The Weeknd") or paste exported CSV lines.',
          style: p.body(12.5, color: p.textSecondary),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: p.box(color: p.surface, radius: 14, glass: true),
          child: TextField(
            controller: _listNameController,
            style: p.body(14),
            decoration: InputDecoration(
              hintText: 'Playlist name (e.g. Gym Hits)',
              hintStyle: p.body(13, color: p.textSecondary.withValues(alpha: 0.6)),
              border: InputBorder.none,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: p.box(color: p.surface, radius: 14, glass: true),
          child: TextField(
            controller: _listBodyController,
            maxLines: 7,
            style: p.body(13.5),
            decoration: InputDecoration(
              hintText:
                  'Blinding Lights - The Weeknd\nHukum - Anirudh\nNight Changes - One Direction',
              hintStyle:
                  p.body(12.5, color: p.textSecondary.withValues(alpha: 0.55)),
              border: InputBorder.none,
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
              ),
            ),
            onPressed: _isBusy ? null : _importFromText,
            icon: const Icon(Icons.auto_fix_high_rounded),
            label: Text(
              _isBusy ? 'Matching Songs...' : 'Build Playlist',
              style: p.label(13, color: Colors.black),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBackupTab(SonicThemePalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Sonic Library Backup', style: p.heading(17)),
        const SizedBox(height: 6),
        Text(
          'Export all your playlists and Liked Songs into a portable JSON backup, or restore them after a reinstall.',
          style: p.body(12.5, color: p.textSecondary),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
                  ),
                ),
                onPressed: _isBusy ? null : _exportBackup,
                icon: const Icon(Icons.backup_rounded, size: 19),
                label: Text(
                  'Export Backup',
                  style: p.label(12, color: Colors.black),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.textPrimary,
                  side: BorderSide(
                    color: p.isRetro
                        ? p.border
                        : Colors.white.withValues(alpha: 0.2),
                    width: p.isRetro ? 2 : 1,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
                  ),
                ),
                onPressed:
                    _isBusy ? null : () => _restoreBackup(fromSavedFile: true),
                icon: Icon(Icons.restore_rounded, color: p.accent, size: 19),
                label: Text('Load Saved', style: p.label(12)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text('Restore from Pasted JSON', style: p.heading(15)),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: p.box(color: p.surface, radius: 14, glass: true),
          child: TextField(
            controller: _backupJsonController,
            maxLines: 6,
            style: p.body(12),
            decoration: InputDecoration(
              hintText:
                  'Paste Sonic backup JSON here (or leave empty to read from clipboard)...',
              hintStyle:
                  p.body(12, color: p.textSecondary.withValues(alpha: 0.55)),
              border: InputBorder.none,
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
              ),
            ),
            onPressed: _isBusy ? null : () => _restoreBackup(),
            child: Text(
              'Restore Backup',
              style: p.label(13, color: Colors.black),
            ),
          ),
        ),
      ],
    );
  }
}

class _SourceBadge extends StatelessWidget {
  final String label;
  final IconData icon;
  final SonicThemePalette p;

  const _SourceBadge({
    required this.label,
    required this.icon,
    required this.p,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: p.box(
        color: p.surface,
        radius: p.isRetro ? 0 : 999,
        glass: true,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: p.accent),
          const SizedBox(width: 5),
          Text(label, style: p.label(10.5, color: p.textPrimary)),
        ],
      ),
    );
  }
}

class _ModePill extends StatelessWidget {
  final String label;
  final bool selected;
  final SonicThemePalette p;
  final VoidCallback onTap;

  const _ModePill({
    required this.label,
    required this.selected,
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? p.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(p.isRetro ? 0 : 999),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: p.label(
              11,
              color: selected ? Colors.black : p.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
