import 'package:flutter_test/flutter_test.dart';
import 'package:prism/widgets/media_widgets.dart';

void main() {
  test('profile picture type comes from the file bytes', () {
    expect(imageMime([0xFF, 0xD8, 0xFF, 0xE0, 0]), 'image/jpeg');
    expect(imageMime([0x89, 0x50, 0x4E, 0x47, 0x0D]), 'image/png');
    expect(imageMime('GIF89a'.codeUnits), 'image/gif');
    expect(imageMime('RIFF\x00\x00\x00\x00WEBPVP8 '.codeUnits), 'image/webp');
    expect(imageMime('RIFF\x00\x00\x00\x00WAVEfmt '.codeUnits), isNull);
    expect(imageMime([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63]), isNull); // HEIC
    expect(imageMime([]), isNull);
  });
}
