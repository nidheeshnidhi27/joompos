import 'dart:io';
import 'package:flutter/material.dart';

/// Returns true if [imagePath] is a remote HTTP/HTTPS URL.
bool isRemoteImageUrl(String? imagePath) {
  if (imagePath == null) return false;
  final trimmed = imagePath.trim().toLowerCase();
  return trimmed.startsWith('http://') || trimmed.startsWith('https://');
}

/// Checks whether a stored [imagePath] points to a remote URL or existing local file.
bool hasValidItemImage(String? imagePath) {
  if (imagePath == null || imagePath.trim().isEmpty) return false;
  if (isRemoteImageUrl(imagePath)) return true;
  return File(imagePath).existsSync();
}

/// Renders an item image from either a remote URL (`image_url`) or local file path.
class ItemImageView extends StatelessWidget {
  final String imagePath;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget Function(BuildContext context)? errorBuilder;

  const ItemImageView({
    super.key,
    required this.imagePath,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.errorBuilder,
  });

  @override
  Widget build(BuildContext context) {
    if (isRemoteImageUrl(imagePath)) {
      return Image.network(
        imagePath.trim(),
        width: width,
        height: height,
        fit: fit,
        errorBuilder: (ctx, _, _) =>
            errorBuilder?.call(ctx) ?? const SizedBox.shrink(),
      );
    }
    return Image.file(
      File(imagePath),
      width: width,
      height: height,
      fit: fit,
      errorBuilder: (ctx, _, _) =>
          errorBuilder?.call(ctx) ?? const SizedBox.shrink(),
    );
  }
}

/// Displays an item's remote or local image if present, falling back cleanly
/// to a colored initial badge.
class ItemImageThumbnail extends StatelessWidget {
  final String? imagePath;
  final String name;
  final int colorValue;
  final double size;
  final double borderRadius;
  final double fontSize;

  const ItemImageThumbnail({
    super.key,
    required this.imagePath,
    required this.name,
    required this.colorValue,
    this.size = 46,
    this.borderRadius = 12,
    this.fontSize = 20,
  });

  @override
  Widget build(BuildContext context) {
    if (hasValidItemImage(imagePath)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: ItemImageView(
          imagePath: imagePath!,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_) => _fallback(),
        ),
      );
    }
    return _fallback();
  }

  Widget _fallback() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color(colorValue).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      alignment: Alignment.center,
      child: Text(
        name.isNotEmpty ? name.substring(0, 1).toUpperCase() : '?',
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          color: Color(colorValue),
        ),
      ),
    );
  }
}
