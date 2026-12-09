import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:kantin_cerdas/features/auth/data/profile_photo_processor.dart';

void main() {
  const processor = ProfilePhotoProcessor();

  test(
    'downscales high-resolution photos while preserving aspect ratio',
    () async {
      final source = image.Image(width: 5000, height: 2500, numChannels: 3);
      image.fill(source, color: image.ColorRgb8(120, 80, 40));

      final output = await processor.process(image.encodePng(source));
      final decoded = image.decodeJpg(output);

      expect(decoded, isNotNull);
      expect(decoded!.width, 512);
      expect(decoded.height, 256);
      expect(output.length, lessThan(ProfilePhotoProcessor.maxOutputBytes));
    },
  );

  test('compresses source bytes larger than 2 MiB to a valid JPEG', () async {
    final source = image.Image(width: 1200, height: 1200, numChannels: 3);
    final random = Random(23);
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        source.setPixelRgb(
          x,
          y,
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        );
      }
    }
    final original = image.encodePng(source);
    expect(original.length, greaterThan(ProfilePhotoProcessor.maxOutputBytes));

    final output = await processor.process(original);
    final decoder = image.JpegDecoder();
    final info = decoder.startDecode(output);

    expect(output.length, lessThan(ProfilePhotoProcessor.maxOutputBytes));
    expect(info, isNotNull);
    expect(info!.width, 512);
    expect(info.height, 512);
  });

  test(
    'flattens transparent PNG pixels onto a white JPEG background',
    () async {
      final source = image.Image(width: 2, height: 2, numChannels: 4);
      image.fill(source, color: image.ColorRgba8(0, 0, 0, 0));

      final output = await processor.process(image.encodePng(source));
      final decoded = image.decodeJpg(output);
      final pixel = decoded!.getPixel(0, 0);

      expect(output[0], 0xff);
      expect(output[1], 0xd8);
      expect(pixel.r, greaterThanOrEqualTo(250));
      expect(pixel.g, greaterThanOrEqualTo(250));
      expect(pixel.b, greaterThanOrEqualTo(250));
    },
  );

  test('applies JPEG EXIF orientation before resizing and encoding', () async {
    final source = image.Image(width: 400, height: 200, numChannels: 3);
    image.fill(source, color: image.ColorRgb8(30, 90, 150));
    source.exif.imageIfd.orientation = 6;

    final output = await processor.process(image.encodeJpg(source));
    final decoded = image.decodeJpg(output);

    expect(decoded, isNotNull);
    expect(decoded!.width, 200);
    expect(decoded.height, 400);
    expect(decoded.exif.imageIfd.hasOrientation, isFalse);
  });

  test('rejects animated WebP with a clear validation message', () async {
    final frames = image.Image(width: 4, height: 4);
    frames.addFrame(image.Image(width: 4, height: 4));
    final animated = image.encodeWebP(frames, lossless: false, quality: 80);

    await expectLater(
      processor.process(Uint8List.fromList(animated)),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Pilih foto tanpa animasi.',
        ),
      ),
    );
  });
}
