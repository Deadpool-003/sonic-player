import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../services/download_manager.dart';

class ArtworkImage extends StatelessWidget {
  static String upgradeUrl(String rawUrl, {double? targetWidth}) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return trimmed;
    final int px = (targetWidth != null && targetWidth >= 140) ? 1200 : 600;
    if (trimmed.contains('googleusercontent.com') || trimmed.contains('ggpht.com')) {
      final qIdx = trimmed.indexOf('?');
      final base = qIdx == -1 ? trimmed : trimmed.substring(0, qIdx);
      if (RegExp(r'=w\d+-h\d+').hasMatch(base)) {
        return base.replaceAll(RegExp(r'=w\d+-h\d+.*$'), '=w$px-h$px-l95-rj');
      }
      if (RegExp(r'=s\d+').hasMatch(base)) {
        return base.replaceAll(RegExp(r'=s\d+.*$'), '=s$px-c-k-c0x00ffffff-no-rj');
      }
      if (!base.contains('=')) {
        return '$base=w$px-h$px-l95-rj';
      }
      return base;
    }
    if (trimmed.contains('ytimg.com/vi/') && (targetWidth == null || targetWidth >= 140)) {
      return trimmed
          .replaceAll('/default.jpg', '/maxresdefault.jpg')
          .replaceAll('/mqdefault.jpg', '/maxresdefault.jpg')
          .replaceAll('/hqdefault.jpg', '/maxresdefault.jpg')
          .replaceAll('/sddefault.jpg', '/maxresdefault.jpg');
    }
    return trimmed;
  }

  static String fallbackYtUrl(String failedUrl) {
    if (failedUrl.contains('/maxresdefault.jpg')) {
      return failedUrl.replaceAll('/maxresdefault.jpg', '/sddefault.jpg');
    }
    if (failedUrl.contains('/sddefault.jpg')) {
      return failedUrl.replaceAll('/sddefault.jpg', '/hqdefault.jpg');
    }
    return '';
  }

  final String url;
  final double? width;
  final double? height;
  final double borderRadius;
  final bool isCircle;
  final IconData fallbackIcon;

  const ArtworkImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.borderRadius = 10,
    this.isCircle = false,
    this.fallbackIcon = Icons.music_note_rounded,
  });

  String? _hqFallbackUrl(String original) {
    if (original.contains('i.ytimg.com/vi/') &&
        original.contains('maxresdefault.jpg')) {
      return original.replaceAll('maxresdefault.jpg', 'hqdefault.jpg');
    }
    return null;
  }

  Widget _placeholder() {
    return Container(
      width: width,
      height: height,
      color: const Color(0xFF1C1C22),
      child: Icon(
        fallbackIcon,
        color: Colors.white24,
        size: (width != null && width! < 70) ? 24 : 48,
      ),
    );
  }

  Widget _wrapShape(Widget child) {
    if (isCircle) return ClipOval(child: child);
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final hdUrl = ArtworkImage.upgradeUrl(url, targetWidth: width);
    if (url.isEmpty) {
      return _wrapShape(SizedBox(width: width, height: height, child: _placeholder()));
    }

    // Direct local file path support
    if (url.startsWith('/') || url.startsWith('file://')) {
      final path = url.startsWith('file://') ? Uri.parse(url).toFilePath() : url;
      final file = File(path);
      return _wrapShape(
        SizedBox(
          width: width,
          height: height,
          child: file.existsSync()
              ? Image.file(
                  file,
                  width: width,
                  height: height,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.high,
                )
              : _placeholder(),
        ),
      );
    }

    final fallbackUrl = _hqFallbackUrl(url);
    final isBareHq =
        url.contains('i.ytimg.com/vi/') && url.contains('hqdefault.jpg');

    Widget buildImg(String imgUrl, {bool cropBlackBars = false}) {
      Widget img = CachedNetworkImage(
        imageUrl: imgUrl,
        width: width,
        height: height,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
        fadeInDuration: const Duration(milliseconds: 180),
        placeholder: (_, _) {
          final localArt = DownloadManager.instance.findLocalArtByUrl(url);
          if (localArt != null) {
            return Image.file(
              File(localArt),
              width: width,
              height: height,
              fit: BoxFit.cover,
            );
          }
          return _placeholder();
        },
        errorWidget: (_, _, _) {
          final localArt = DownloadManager.instance.findLocalArtByUrl(url);
          if (localArt != null) {
            return Image.file(
              File(localArt),
              width: width,
              height: height,
              fit: BoxFit.cover,
            );
          }
          if (fallbackUrl != null && imgUrl != fallbackUrl) {
            return buildImg(fallbackUrl, cropBlackBars: true);
          }
          return _placeholder();
        },
      );

      if (cropBlackBars) {
        img = Transform.scale(scale: 1.36, child: img);
      }
      return img;
    }

    return _wrapShape(
      SizedBox(
        width: width,
        height: height,
        child: buildImg(url, cropBlackBars: isBareHq),
      ),
    );
  }
}
