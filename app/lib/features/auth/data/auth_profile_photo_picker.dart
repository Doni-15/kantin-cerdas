import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import 'package:kantin_cerdas/features/auth/data/profile_photo_processor.dart';

typedef ProfilePhoto = ({Uint8List bytes, String mimeType});

const _imageTypes = XTypeGroup(
  label: 'Foto profil',
  extensions: ['jpg', 'jpeg', 'png', 'webp'],
  mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
);

Future<ProfilePhoto?> pickAuthProfilePhoto() async {
  final file = await openFile(acceptedTypeGroups: [_imageTypes]);
  if (file == null) return null;
  final rawBytes = await file.readAsBytes();
  final jpegBytes = await const ProfilePhotoProcessor().process(rawBytes);
  return (bytes: jpegBytes, mimeType: 'image/jpeg');
}
