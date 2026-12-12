import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/id_gen.dart';

/// Where a photo comes from.
enum PhotoSource { camera, gallery }

/// How a stored photo reference should be read. A `photo_urls` entry is one of:
///
/// * a **remote** `https://…` URL — uploaded to the `report-photos` bucket, the
///   only kind the MAO and the web portal can open;
/// * a **local** file path — taken on this phone and not uploaded yet (no
///   signal in the field, or the app is running without a backend);
/// * a **data** URI — the web build, which has no file system.
class PhotoRef {
  const PhotoRef._();

  static bool isRemote(String ref) =>
      ref.startsWith('http://') || ref.startsWith('https://');
  static bool isData(String ref) => ref.startsWith('data:');
  static bool isLocal(String ref) => !isRemote(ref) && !isData(ref);

  /// Whether any reference still has to be uploaded.
  static bool anyPending(Iterable<String> refs) => refs.any((r) => !isRemote(r));
}

/// Captures photos and gets them to the `report-photos` Storage bucket.
///
/// Capture never needs the network: the picture is written to the app's own
/// storage and the form carries its path. [persist] uploads whatever is still
/// local when the form is saved, and keeps the local reference for anything that
/// fails, so a farmer without signal can still file the report — [persist] is
/// called again later (see `AppActions.syncPendingPhotos`) to finish the job.
class PhotoService {
  PhotoService({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;
  final ImagePicker _picker = ImagePicker();

  /// The Storage bucket every photo goes to (see migration 009).
  static const bucket = 'report-photos';

  /// Photos allowed on one report or farm. Enough to show a damaged field from
  /// several sides; few enough to upload over a weak connection.
  static const maxPhotos = 5;

  /// Opens the camera or gallery. Returns the reference to store, or null if
  /// the person backed out. Images are downscaled so a report stays small on a
  /// weak connection (≈ 200–400 KB each).
  Future<String?> capture(PhotoSource source) async {
    final picked = await _picker.pickImage(
      source: source == PhotoSource.camera
          ? ImageSource.camera
          : ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 75,
    );
    if (picked == null) return null;
    final bytes = await picked.readAsBytes();
    final ext = _extensionOf(picked.name.isNotEmpty ? picked.name : picked.path);

    if (kIsWeb) {
      return 'data:${_mimeFor(ext)};base64,${base64Encode(bytes)}';
    }
    final docs = await getApplicationDocumentsDirectory();
    final folder = Directory('${docs.path}${Platform.pathSeparator}report_photos');
    if (!await folder.exists()) await folder.create(recursive: true);
    final file =
        File('${folder.path}${Platform.pathSeparator}${IdGen.uuid()}.$ext');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Uploads every reference in [refs] that is not already remote into
  /// `[bucket]/[folder]/`, and returns the list with each replaced by its public
  /// URL. A photo that cannot be uploaded (offline, no backend) keeps its
  /// original reference. Uploaded local copies are deleted.
  Future<List<String>> persist(List<String> refs,
      {required String folder}) async {
    final client = _client;
    if (client == null) return refs;
    final out = <String>[];
    for (final ref in refs) {
      if (PhotoRef.isRemote(ref)) {
        out.add(ref);
        continue;
      }
      try {
        final bytes = await _read(ref);
        if (bytes == null) {
          // The file is gone (cleared by the OS). Keeping a dead reference would
          // show a broken image forever, so it is dropped.
          continue;
        }
        final ext = PhotoRef.isData(ref) ? _extFromDataUri(ref) : _extensionOf(ref);
        final path = '$folder/${IdGen.uuid()}.$ext';
        await client.storage.from(bucket).uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(contentType: _mimeFor(ext)),
            );
        out.add(client.storage.from(bucket).getPublicUrl(path));
        if (PhotoRef.isLocal(ref)) _deleteQuietly(ref);
      } on Object {
        out.add(ref);
      }
    }
    return out;
  }

  Future<Uint8List?> _read(String ref) async {
    if (PhotoRef.isData(ref)) {
      final comma = ref.indexOf(',');
      return comma < 0 ? null : base64Decode(ref.substring(comma + 1));
    }
    final file = File(ref);
    return await file.exists() ? file.readAsBytes() : null;
  }

  void _deleteQuietly(String path) {
    try {
      File(path).deleteSync();
    } on Object {
      // Best effort: a leftover cache file is harmless.
    }
  }

  static String _extensionOf(String nameOrPath) {
    final dot = nameOrPath.lastIndexOf('.');
    final ext = dot < 0 ? '' : nameOrPath.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'png' => 'png',
      'webp' => 'webp',
      _ => 'jpg',
    };
  }

  static String _extFromDataUri(String uri) {
    if (uri.startsWith('data:image/png')) return 'png';
    if (uri.startsWith('data:image/webp')) return 'webp';
    return 'jpg';
  }

  static String _mimeFor(String ext) => switch (ext) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
}
