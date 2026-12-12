import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../media/photo_service.dart';
import '../../providers/core_providers.dart';

/// One stored photo — a remote URL, a file on this phone, or a data URI (see
/// [PhotoRef]) — drawn at whatever size its parent gives it.
class PhotoImage extends StatelessWidget {
  const PhotoImage(this.photoRef, {super.key, this.fit = BoxFit.cover});

  final String photoRef;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final broken = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(Icons.broken_image_outlined,
          color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
    if (PhotoRef.isRemote(photoRef)) {
      return Image.network(
        photoRef,
        fit: fit,
        errorBuilder: (_, _, _) => broken,
        loadingBuilder: (_, child, progress) => progress == null
            ? child
            : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (PhotoRef.isData(photoRef)) {
      try {
        return Image.memory(base64Decode(photoRef.substring(photoRef.indexOf(',') + 1)),
            fit: fit, errorBuilder: (_, _, _) => broken);
      } on Object {
        return broken;
      }
    }
    if (kIsWeb) return broken;
    return Image.file(File(photoRef),
        fit: fit, errorBuilder: (_, _, _) => broken);
  }
}

/// Full-screen, pinch-to-zoom viewer for a report's photos.
class PhotoViewerScreen extends StatefulWidget {
  const PhotoViewerScreen({super.key, required this.photos, this.initialIndex = 0});

  final List<String> photos;
  final int initialIndex;

  @override
  State<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends State<PhotoViewerScreen> {
  late final PageController _controller =
      PageController(initialPage: widget.initialIndex);
  late int _page = widget.initialIndex;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('Photo ${_page + 1} of ${widget.photos.length}'),
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.photos.length,
        onPageChanged: (i) => setState(() => _page = i),
        itemBuilder: (_, i) => InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Center(child: PhotoImage(widget.photos[i], fit: BoxFit.contain)),
        ),
      ),
    );
  }
}

/// Opens [PhotoViewerScreen] on [photos] at [index].
void openPhotoViewer(BuildContext context, List<String> photos, int index) {
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => PhotoViewerScreen(photos: photos, initialIndex: index),
  ));
}

/// A read-only row of photo thumbnails; tapping one opens the viewer. Renders
/// nothing when there are no photos.
class PhotoStrip extends StatelessWidget {
  const PhotoStrip({super.key, required this.photos, this.size = 72});

  final List<String> photos;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (photos.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: size,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: photos.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) => GestureDetector(
          onTap: () => openPhotoViewer(context, photos, i),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(width: size, height: size, child: PhotoImage(photos[i])),
          ),
        ),
      ),
    );
  }
}

/// Editable photo list for a form: thumbnails with a remove button, and an
/// "Add photo" tile that offers the camera or the gallery.
///
/// The parent owns the list ([photos]) and gets every change through
/// [onChanged]; nothing is uploaded here — the parent calls
/// `PhotoService.persist` when the form is saved.
class PhotoPickerField extends ConsumerStatefulWidget {
  const PhotoPickerField({
    super.key,
    required this.photos,
    required this.onChanged,
    this.label = 'Photos',
    this.hint,
    this.required = false,
  });

  final List<String> photos;
  final ValueChanged<List<String>> onChanged;
  final String label;
  final String? hint;

  /// Marks the label as required (the parent enforces it).
  final bool required;

  @override
  ConsumerState<PhotoPickerField> createState() => _PhotoPickerFieldState();
}

class _PhotoPickerFieldState extends ConsumerState<PhotoPickerField> {
  bool _busy = false;

  Future<void> _add() async {
    final source = await showModalBottomSheet<PhotoSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.of(ctx).pop(PhotoSource.camera),
            ),
            ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                onTap: () => Navigator.of(ctx).pop(PhotoSource.gallery),
              ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final captured = await ref.read(photoServiceProvider).capture(source);
      if (captured != null && mounted) {
        widget.onChanged([...widget.photos, captured]);
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Could not add the photo: ${_friendly(e)}')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _friendly(Object e) {
    final text = '$e';
    return text.contains('permission') || text.contains('access_denied')
        ? 'allow camera / photo access in your phone settings and try again.'
        : text;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final full = widget.photos.length >= PhotoService.maxPhotos;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.required ? '${widget.label} *' : widget.label,
            style: theme.textTheme.labelLarge
                ?.copyWith(fontWeight: FontWeight.w600)),
        if (widget.hint != null)
          Text(widget.hint!,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < widget.photos.length; i++)
              _Thumb(
                photoRef: widget.photos[i],
                onOpen: () => openPhotoViewer(context, widget.photos, i),
                onRemove: () => widget.onChanged([
                  for (var j = 0; j < widget.photos.length; j++)
                    if (j != i) widget.photos[j],
                ]),
              ),
            if (!full)
              InkWell(
                onTap: _busy ? null : _add,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.outline),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: _busy
                      ? const Center(
                          child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2)))
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_a_photo_outlined,
                                color: theme.colorScheme.primary),
                            const SizedBox(height: 4),
                            Text('Add photo',
                                style: theme.textTheme.labelSmall),
                          ],
                        ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text('${widget.photos.length} of ${PhotoService.maxPhotos}',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb(
      {required this.photoRef, required this.onOpen, required this.onRemove});

  final String photoRef;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 84,
      height: 84,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: onOpen,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: PhotoImage(photoRef),
            ),
          ),
          if (!PhotoRef.isRemote(photoRef))
            Positioned(
              left: 4,
              bottom: 4,
              child: Tooltip(
                message: 'Saved on this phone — uploads when you have signal',
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                      color: Colors.black54, shape: BoxShape.circle),
                  child: const Icon(Icons.cloud_off, size: 12, color: Colors.white),
                ),
              ),
            ),
          Positioned(
            top: 2,
            right: 2,
            child: InkWell(
              onTap: onRemove,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(
                    color: Colors.black54, shape: BoxShape.circle),
                child: const Icon(Icons.close, size: 16, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
