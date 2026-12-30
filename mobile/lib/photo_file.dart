import 'dart:typed_data';

const _exif = [0x45, 0x78, 0x69, 0x66, 0, 0]; // "Exif"
const _jfif = [0x4A, 0x46, 0x49, 0x46, 0]; // "JFIF"
const _icc = [0x49, 0x43, 0x43, 0x5F, 0x50, 0x52, 0x4F, 0x46, 0x49, 0x4C, 0x45, 0]; // "ICC_PROFILE"
const _tables = [0xC4, 0xCC, 0xDA, 0xDB, 0xDD]; // what decoding needs besides the frame header
const _adobe = [0x41, 0x64, 0x6F, 0x62, 0x65]; // "Adobe"

/// A JPEG without its hidden details, such as the exact time, phone model, thumbnails and comments.
///
/// Keeps the picture data as it is, and only what is needed to show it correctly: the rotation and the colors.
/// Cleaning a clean file changes nothing. Throws a [FormatException] for anything but a complete JPEG.
Uint8List cleanJpeg(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) throw const FormatException('Not a JPEG');
  Uint8List? jfif;
  int? rotation;
  final rest = BytesBuilder(copy: false);
  var hasFrame = false, hasPicture = false;
  var at = 2;

  int byte(int index) => index < bytes.length ? bytes[index] : throw const FormatException('The JPEG is cut off');

  while (true) {
    if (byte(at) != 0xFF) throw const FormatException('Damaged JPEG');
    while (byte(at + 1) == 0xFF) {
      at++; // padding
    }
    final marker = byte(at + 1);
    if (marker == 0xD9) break; // the end; anything after it is dropped
    if (marker < 0xC0 || (marker >= 0xD0 && marker <= 0xD8)) throw const FormatException('Damaged JPEG');
    final length = byte(at + 2) << 8 | byte(at + 3);
    var end = at + 2 + length;
    if (length < 2 || end > bytes.length) throw const FormatException('The JPEG is cut off');
    final content = Uint8List.sublistView(bytes, at + 4, end);

    if (marker == 0xDA) {
      // The compressed picture follows its header, up to the next real marker.
      while (byte(end) != 0xFF || byte(end + 1) == 0 || (byte(end + 1) >= 0xD0 && byte(end + 1) <= 0xD7)) {
        end++;
      }
      hasPicture = true;
    }
    final isFrame = marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC;
    hasFrame |= isFrame;

    if (marker == 0xE0 && _startsWith(content, _jfif) && content.length >= 14) {
      jfif ??= Uint8List.fromList([0xFF, 0xE0, 0, 16, ...content.take(12), 0, 0]); // without its thumbnail
    } else if (marker == 0xE1 && _startsWith(content, _exif)) {
      rotation ??= _rotationIn(Uint8List.sublistView(content, _exif.length));
    }
    if (marker == 0xEE && _startsWith(content, _adobe) && content.length >= 12) {
      rest.add([0xFF, 0xEE, 0, 14, ...content.take(12)]); // how the colors are stored
    } else if (isFrame || _tables.contains(marker) || (marker == 0xE2 && _startsWith(content, _icc))) {
      rest
        ..add(const [0xFF])
        ..add(Uint8List.sublistView(bytes, at + 1, end));
    }
    at = end;
  }
  if (!hasFrame || !hasPicture) throw const FormatException('The JPEG has no picture');

  return (BytesBuilder()
        ..add(const [0xFF, 0xD8])
        ..add(jfif ?? const [])
        ..add(rotation == null || rotation == 1 ? const [] : _rotationSegment(rotation))
        ..add(rest.takeBytes())
        ..add(const [0xFF, 0xD9]))
      .takeBytes();
}

bool _startsWith(Uint8List content, List<int> name) {
  if (content.length < name.length) return false;
  for (var i = 0; i < name.length; i++) {
    if (content[i] != name[i]) return false;
  }
  return true;
}

/// How to turn the picture, from 1 (upright) to 8, or null when the EXIF data does not say.
int? _rotationIn(Uint8List tiff) {
  try {
    final data = ByteData.sublistView(tiff);
    final endian = switch (data.getUint16(0)) {
      0x4949 => Endian.little,
      0x4D4D => Endian.big,
      _ => null,
    };
    if (endian == null) return null;
    final start = data.getUint32(4, endian);
    final count = data.getUint16(start, endian);
    for (var i = 0; i < count; i++) {
      final entry = start + 2 + i * 12;
      if (data.getUint16(entry, endian) != 0x0112) continue;
      final value = data.getUint16(entry + 8, endian);
      return value >= 1 && value <= 8 ? value : null;
    }
  } on RangeError {
    // Damaged EXIF data, which viewers ignore too.
  }
  return null;
}

/// EXIF data that holds only the rotation.
List<int> _rotationSegment(int rotation) => [
  0xFF, 0xE1, 0, 34, ..._exif, //
  0x4D, 0x4D, 0, 42, 0, 0, 0, 8, // big-endian, with the first entry list at byte 8
  0, 1, // one entry: orientation, a single 16-bit number
  0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, rotation, 0, 0,
  0, 0, 0, 0, // no other list
];
