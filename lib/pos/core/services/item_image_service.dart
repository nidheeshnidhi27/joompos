import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Picks product/menu images from Gallery or Camera and persists them inside
/// app-managed storage so they survive OS cache cleanups.
class ItemImageService {
  static final ImagePicker _picker = ImagePicker();
  static const Uuid _uuid = Uuid();

  static Future<String?> pickAndSaveImage(ImageSource source) async {
    final picked = await _picker.pickImage(
      source: source,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 85,
    );
    if (picked == null) return null;

    final docsDir = await getApplicationDocumentsDirectory();
    final imagesDir = Directory(p.join(docsDir.path, 'item_images'));
    if (!await imagesDir.exists()) {
      await imagesDir.create(recursive: true);
    }

    final ext = p.extension(picked.path).isNotEmpty
        ? p.extension(picked.path).toLowerCase()
        : '.jpg';
    final fileName = 'item_${_uuid.v4()}$ext';
    final targetPath = p.join(imagesDir.path, fileName);

    final copied = await File(picked.path).copy(targetPath);
    return copied.path;
  }

  /// Safely removes an app-managed item image file when replaced or cleared.
  static Future<void> deleteManagedImage(String? path) async {
    if (path == null || path.trim().isEmpty) return;
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final imagesRoot = p.join(docsDir.path, 'item_images');
      if (!p.isWithin(imagesRoot, path)) return;
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Non-fatal cleanup
    }
  }
}
