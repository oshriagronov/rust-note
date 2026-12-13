import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    show ImagePickerPlatform;

enum PhotoSource { files, gallery, camera, document }

Future<XFile?> _choosePhoto(PhotoSource source) async {
  if (source == PhotoSource.files) {
    return openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Images',
          mimeTypes: ['image/*'],
          uniformTypeIdentifiers: ['public.image'],
          extensions: ['png', 'jpg', 'jpeg', 'webp', 'heic', 'heif'],
        ),
      ],
    );
  }
  final platform = ImagePickerPlatform.instance;
  if (source == PhotoSource.gallery && platform is ImagePickerAndroid) {
    platform.useAndroidPhotoPicker = true;
  }
  return ImagePicker().pickImage(
    source: source == PhotoSource.camera
        ? ImageSource.camera
        : ImageSource.gallery,
    maxWidth: 2000,
    maxHeight: 2000,
    requestFullMetadata: false,
  );
}

Future<Uint8List?> pickPhoto(PhotoSource source) async {
  final file = await _choosePhoto(source);
  if (file == null) return null;
  if (await file.length() > 16 * 1024 * 1024) {
    throw const FormatException('Photo exceeds 16 MiB');
  }
  final bytes = await file.readAsBytes();
  final png =
      bytes.length >= 4 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4e &&
      bytes[3] == 0x47;
  final jpeg = bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xd8;
  if (png || jpeg) return bytes;

  // A gallery may return HEIC or another format the system can decode.
  // Normalize it before passing the photo to the PNG/JPEG importer in Rust.
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width * descriptor.height > 20000000) {
      throw const FormatException('Photo exceeds 20 million pixels');
    }
    final scale = math.min(
      1.0,
      800 / math.max(descriptor.width, descriptor.height),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const FormatException('Could not encode photo');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
