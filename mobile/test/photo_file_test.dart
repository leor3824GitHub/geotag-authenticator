import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:geotag_capture/photo_file.dart';

/// A synthetic 8 by 4 pixel picture without any details.
final plainJpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4pLSwzOko+MzZGNywtQFdBRkxOUlNSMj5aYVpQ'
  'YEpRUk//2wBDAQ4ODhMREyYVFSZPNS01T09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT0//wgARCAAEAAgD'
  'ASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAT/xAAVAQEBAAAAAAAAAAAAAAAAAAACBP/aAAwDAQACEAMQAAABpE6//8QAFhABAQEAAAAA'
  'AAAAAAAAAAAAAwAE/9oACAEBAAEFAiznf//EABgRAAIDAAAAAAAAAAAAAAAAAAACBBMx/9oACAEDAQE/AYrtXp//xAAXEQEAAwAAAAAAAAAAAAAA'
  'AAACABEx/9oACAECAQE/AWlez//EABUQAQEAAAAAAAAAAAAAAAAAAAAx/9oACAEBAAY/Ao//xAAVEAEBAAAAAAAAAAAAAAAAAAAAIf/aAAgBAQAB'
  'PyGd/9oADAMBAAIAAwAAABAH/8QAFxEAAwEAAAAAAAAAAAAAAAAAABEhkf/aAAgBAwEBPxBdWn//xAAWEQADAAAAAAAAAAAAAAAAAAAAQZH/2gAI'
  'AQIBAT8Qeqf/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oACAEBAAE/EBf/2Q==',
);

List<int> segment(int marker, List<int> content) => [
  0xFF, marker, (content.length + 2) >> 8, (content.length + 2) & 0xFF, ...content, //
];

/// EXIF data as a camera writes it: the model and time as text, then the rotation.
List<int> exif({required int rotation, bool little = false}) {
  final data = ByteData(8 + 2 + 3 * 12 + 4);
  final endian = little ? Endian.little : Endian.big;
  data
    ..setUint16(0, little ? 0x4949 : 0x4D4D)
    ..setUint16(2, 42, endian)
    ..setUint32(4, 8, endian)
    ..setUint16(8, 3, endian);
  for (final (i, (tag, type)) in [(0x0110, 2), (0x0132, 2), (0x0112, 3)].indexed) {
    data
      ..setUint16(10 + i * 12, tag, endian)
      ..setUint16(12 + i * 12, type, endian)
      ..setUint32(14 + i * 12, 1, endian);
  }
  data.setUint16(10 + 2 * 12 + 8, rotation, endian);
  return [...latin1.encode('Exif\x00\x00'), ...data.buffer.asUint8List(), ...latin1.encode('SecretPhone 2026:01:10 12:34:56')];
}

/// [plainJpeg] with these segments right after its start.
Uint8List withSegments(List<List<int>> segments, {List<int> after = const []}) => Uint8List.fromList([
  ...plainJpeg.take(2), for (final s in segments) ...s, ...plainJpeg.skip(2), ...after, //
]);

Future<(int, int, Uint8List)> pixels(Uint8List jpeg) async {
  final image = (await (await ui.instantiateImageCodec(jpeg)).getNextFrame()).image;
  final data = (await image.toByteData())!.buffer.asUint8List();
  return (image.width, image.height, data);
}

void main() {
  test('a photo without details stays the same, byte for byte', () => expect(cleanJpeg(plainJpeg), plainJpeg));

  test('removes time, model, comments, extra pictures and whatever follows the image', () {
    final photo = withSegments([
      segment(0xE1, exif(rotation: 1)),
      segment(0xE1, latin1.encode('http://ns.adobe.com/xap/1.0/\x00Secret')),
      segment(0xE2, latin1.encode('MPF\x00Secret')),
      segment(0xED, latin1.encode('Photoshop 3.0\x00Secret')),
      segment(0xFE, latin1.encode('Secret comment')),
      segment(0xE0, latin1.encode('JFXX\x00Secret')),
    ], after: latin1.encode('Secret video'));
    expect(latin1.decode(photo), contains('Secret'));
    expect(cleanJpeg(photo), plainJpeg);
  });

  test('removes the thumbnail in a JFIF header', () {
    final photo = Uint8List.fromList([
      0xFF, 0xD8, //
      ...segment(0xE0, [...latin1.encode('JFIF\x00'), 1, 1, 0, 0, 1, 0, 1, 1, 1, 9, 9, 9]),
      ...plainJpeg.skip(20),
    ]);
    expect(cleanJpeg(photo), plainJpeg);
  });

  test('drops unusual segments, and cuts what follows the Adobe color setting', () {
    final adobe = [...latin1.encode('Adobe'), 0, 100, 0, 0, 0, 0, 1];
    for (final marker in [0xC8, 0xDC, 0xDE, 0xDF, 0xF0]) {
      expect(cleanJpeg(withSegments([segment(marker, latin1.encode('Secret'))])), plainJpeg, reason: '$marker');
    }
    final clean = cleanJpeg(withSegments([segment(0xEE, [...adobe, ...latin1.encode('Secret')])]));
    expect(clean, cleanJpeg(withSegments([segment(0xEE, adobe)])));
    expect(latin1.decode(clean), allOf(contains('Adobe'), isNot(contains('Secret'))));
  });

  test('keeps the color profile', () {
    final profile = segment(0xE2, latin1.encode('ICC_PROFILE\x00\x01\x01colors'));
    expect(latin1.decode(cleanJpeg(withSegments([profile]))), contains('ICC_PROFILE\x00\x01\x01colors'));
  });

  for (var rotation = 1; rotation <= 8; rotation++) {
    for (final little in [true, false]) {
      test('looks the same with rotation $rotation, ${little ? 'little' : 'big'}-endian', () async {
        final photo = withSegments([segment(0xE1, exif(rotation: rotation, little: little))]);
        final clean = cleanJpeg(photo);
        expect(latin1.decode(clean), isNot(contains('Secret')));
        final (width, height, before) = await pixels(photo);
        expect((width, height), rotation < 5 ? (8, 4) : (4, 8));
        final (cleanWidth, cleanHeight, after) = await pixels(clean);
        expect((cleanWidth, cleanHeight), (width, height));
        expect(after, before);
        expect(cleanJpeg(clean), clean);
      });
    }
  }

  test('damaged EXIF data is dropped', () {
    for (final damaged in [
      exif(rotation: 9),
      exif(rotation: 6).take(30).toList(),
      latin1.encode('Exif\x00\x00'),
      latin1.encode('Exif\x00\x00MM\x00\x2A\xFF\xFF\xFF\xFF'),
    ]) {
      expect(cleanJpeg(withSegments([segment(0xE1, damaged)])), plainJpeg);
    }
  });

  test('refuses anything but a complete JPEG', () {
    for (var length = 0; length < plainJpeg.length; length++) {
      expect(() => cleanJpeg(Uint8List.sublistView(plainJpeg, 0, length)), throwsFormatException, reason: '$length');
    }
    for (final other in [
      [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      [0xFF, 0xD8, 0xFF, 0xD9], // no picture
      [0xFF, 0xD8, 0x00, 0x00, 0xFF, 0xD9],
    ]) {
      expect(() => cleanJpeg(Uint8List.fromList(other)), throwsFormatException, reason: '$other');
    }
  });
}
