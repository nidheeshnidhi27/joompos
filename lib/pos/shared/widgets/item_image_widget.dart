import 'dart:io';
import 'package:flutter/material.dart';

/// Displays an item's local image file if present, falling back cleanly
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

  bool get _hasValidFile {
    if (imagePath == null || imagePath!.trim().isEmpty) return false;
    return File(imagePath!).existsSync();
  }

  @override
  Widget build(BuildContext context) {
    if (_hasValidFile) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Image.file(
          File(imagePath!),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallback(),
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

/// Checks whether a stored [imagePath] points to an existing local image file.
bool hasValidItemImage(String? imagePath) {
  if (imagePath == null || imagePath.trim().isEmpty) return false;
  return File(imagePath).existsSync();
}
