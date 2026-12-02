import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:image/image.dart' as image;

import 'workforce_group_settings.dart';

const _maxSourceBytes = 4 * 1024 * 1024;

Future<Uint8List?> pickWorkforceGroupPhoto() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Group photo',
        extensions: ['jpg', 'jpeg', 'png', 'webp'],
        mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
        uniformTypeIdentifiers: [
          'public.jpeg',
          'public.png',
          'org.webmproject.webp',
        ],
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > _maxSourceBytes) {
    throw const FormatException('Choose a JPG, PNG or WebP image up to 4 MB.');
  }
  return normalizeWorkforceGroupPhoto(await file.readAsBytes());
}

Future<Uint8List> normalizeWorkforceGroupPhoto(Uint8List input) async {
  const invalid = FormatException(
    'Choose a valid JPG, PNG or WebP image up to 4 MB.',
  );
  if (input.length < 12 || input.length > _maxSourceBytes) throw invalid;
  final prefix = ByteData.sublistView(input);
  final jpeg = prefix.getUint16(0) == 0xffd8 && input[2] == 0xff;
  final png =
      prefix.getUint32(0) == 0x89504e47 && prefix.getUint32(4) == 0x0d0a1a0a;
  final webp =
      prefix.getUint32(0) == 0x52494646 && prefix.getUint32(8) == 0x57454250;
  if (!jpeg && !png && !webp) throw invalid;

  try {
    // Encoded ImageDescriptor width/height throw on Flutter Web. Read the
    // header before invoking the platform codec, which can allocate pixels.
    final header = jpeg
        ? image.JpegDecoder().startDecode(input)
        : webp
        ? image.WebPDecoder().startDecode(input)
        : null;
    if (png &&
        (input.length < 33 ||
            prefix.getUint32(8) != 13 ||
            prefix.getUint32(12) != 0x49484452)) {
      throw invalid;
    }
    final width = png ? prefix.getUint32(16) : header?.width ?? 0;
    final height = png ? prefix.getUint32(20) : header?.height ?? 0;
    if (width < 1 || height < 1 || width > 4096 || height > 4096) {
      throw const FormatException(
        'Choose a valid image no larger than 4096 × 4096 pixels.',
      );
    }
    final codec = await ui.instantiateImageCodec(
      input,
      allowUpscaling: false,
      targetWidth: width >= height && width > 256 ? 256 : null,
      targetHeight: height > width && height > 256 ? 256 : null,
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        if (image.width > 256 || image.height > 256) throw invalid;
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw invalid;
        // Keep the pixels and strip ancillary chunks from the platform encoder.
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        if (bytes.length < 57) throw invalid;
        final stripped = BytesBuilder()
          ..add(Uint8List.sublistView(bytes, 0, 33));
        var ended = false;
        for (var at = 33; at <= bytes.length - 12;) {
          final length = data.getUint32(at);
          final end = at + length + 12;
          if (end > bytes.length) throw invalid;
          final chunk = data.getUint32(at + 4);
          if (chunk == 0x49444154 || chunk == 0x49454e44) {
            stripped.add(Uint8List.sublistView(bytes, at, end));
          }
          if (chunk == 0x49454e44) {
            ended = end == bytes.length;
            break;
          }
          at = end;
        }
        if (!ended || stripped.length > workforceGroupPhotoMaxBytes) {
          throw invalid;
        }
        return stripped.takeBytes();
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } on FormatException {
    rethrow;
  } catch (_) {
    throw invalid;
  }
}
