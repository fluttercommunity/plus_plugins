import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';

/// Widget for displaying a preview of images
class ImagePreviews extends StatelessWidget {
  /// The displayed images
  final List<XFile> images;

  /// Callback when an image should be removed
  final Function(int)? onDelete;

  /// Creates a widget for preview of [images].
  const ImagePreviews(this.images, {super.key, this.onDelete});

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) {
      return const SizedBox.shrink();
    }

    final imageWidgets = <Widget>[];
    for (var i = 0; i < images.length; i++) {
      imageWidgets.add(
        _ImagePreview(
          images[i],
          onDelete: onDelete != null ? () => onDelete!(i) : null,
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: imageWidgets),
    );
  }
}

class _ImagePreview extends StatelessWidget {
  final XFile image;
  final VoidCallback? onDelete;

  const _ImagePreview(this.image, {this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: Stack(
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200, maxHeight: 200),
            child: switch (image) {
              FileSystemXFile(:final path) => Image.file(File(path)),
              final image => Image.network(image.uri),
            },
          ),
          Positioned(
            right: 0,
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: FloatingActionButton(
                backgroundColor: Colors.red,
                onPressed: onDelete,
                child: const Icon(Icons.delete),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
