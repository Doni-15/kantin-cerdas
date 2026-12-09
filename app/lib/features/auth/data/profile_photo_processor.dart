import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as image;

class ProfilePhotoProcessor {
  const ProfilePhotoProcessor();

  static const maxOutputBytes = 2 * 1024 * 1024;
  static const _maxOutputSide = 512;

  Future<Uint8List> process(Uint8List bytes) =>
      Isolate.run(() => _process(bytes));

  static Uint8List _process(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const FormatException(
        'Pilih foto JPEG, PNG, atau WebP yang valid.',
      );
    }

    try {
      final decoder = image.findDecoderForData(bytes);
      if (decoder == null ||
          !const {
            image.ImageFormat.jpg,
            image.ImageFormat.png,
            image.ImageFormat.webp,
          }.contains(decoder.format)) {
        throw const FormatException(
          'Pilih foto JPEG, PNG, atau WebP yang valid.',
        );
      }

      final info = decoder.startDecode(bytes);
      if (info == null) {
        throw const FormatException(
          'Pilih foto JPEG, PNG, atau WebP yang valid.',
        );
      }

      final isAnimatedWebp =
          decoder is image.WebPDecoder && decoder.info?.hasAnimation == true;
      if (isAnimatedWebp || decoder.numFrames() > 1) {
        throw const FormatException('Pilih foto tanpa animasi.');
      }

      final decoded = decoder.decodeFrame(0);
      if (decoded == null) {
        throw const FormatException(
          'Pilih foto JPEG, PNG, atau WebP yang valid.',
        );
      }

      final oriented = image.bakeOrientation(decoded);
      var resized = _resizeToMaxSide(oriented, _maxOutputSide);
      var quality = 85;

      while (true) {
        final flattened = image.Image(
          width: resized.width,
          height: resized.height,
          numChannels: 3,
        );
        image.fill(flattened, color: image.ColorRgb8(255, 255, 255));
        image.compositeImage(flattened, resized);

        final jpeg = image.encodeJpg(flattened, quality: quality);
        if (jpeg.length < maxOutputBytes) {
          _validateOutput(jpeg);
          return jpeg;
        }

        if (quality > 45) {
          quality = (quality - 10).clamp(45, 85);
          continue;
        }

        if (resized.width == 1 && resized.height == 1) {
          throw const FormatException(
            'Foto tidak dapat dikompresi hingga ukuran maksimal 2 MB.',
          );
        }

        final currentMaxSide = resized.width > resized.height
            ? resized.width
            : resized.height;
        final nextMaxSide = (currentMaxSide * 0.8).floor().clamp(
          1,
          currentMaxSide,
        );
        resized = _resizeToMaxSide(resized, nextMaxSide);
        quality = 85;
      }
    } on image.ImageException {
      throw const FormatException(
        'Foto tidak dapat dibaca. Pilih foto JPEG, PNG, atau WebP yang valid.',
      );
    } on RangeError {
      throw const FormatException(
        'Foto tidak dapat diproses. Pilih foto lain yang valid.',
      );
    }
  }

  static image.Image _resizeToMaxSide(image.Image source, int maxSide) {
    if (source.width <= maxSide && source.height <= maxSide) {
      return source;
    }

    if (source.width >= source.height) {
      return image.copyResize(
        source,
        width: maxSide,
        interpolation: image.Interpolation.average,
      );
    }

    return image.copyResize(
      source,
      height: maxSide,
      interpolation: image.Interpolation.average,
    );
  }

  static void _validateOutput(Uint8List bytes) {
    if (bytes.length >= maxOutputBytes ||
        bytes.length < 3 ||
        bytes[0] != 0xff ||
        bytes[1] != 0xd8 ||
        bytes[2] != 0xff) {
      throw const FormatException(
        'Foto tidak dapat dikompresi ke format JPEG dengan ukuran yang valid.',
      );
    }

    final decoder = image.JpegDecoder();
    final info = decoder.startDecode(bytes);
    if (info == null ||
        decoder.numFrames() != 1 ||
        info.width > 4096 ||
        info.height > 4096) {
      throw const FormatException(
        'Foto hasil kompresi tidak memenuhi batas ukuran yang valid.',
      );
    }
  }
}
