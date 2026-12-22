import 'package:flutter_test/flutter_test.dart';
import 'package:prism/api/jellyfin_api.dart';

void main() {
  test('links carry the token as ApiKey, not the legacy api_key', () {
    final t = TrickplayInfo.parse({
      'src': {
        '320': {
          'Width': 320, 'Height': 180, 'TileWidth': 10, 'TileHeight': 10,
          'ThumbnailCount': 142, 'Interval': 10000, //
        }
      }
    })!;
    for (final u in [
      api.trickplayUrl('i', t, 0),
      api.imageUrl('i'),
      api.streamUrl('i'),
      api.userImageUrl('u'),
      api.personImageUrl('p'),
      api.chapterImageUrl('i', 0, 't'),
      api.subtitleUrl('i', 's', 0),
    ]) {
      expect(Uri.parse(u).queryParameters, contains('ApiKey'), reason: u);
      expect(u, isNot(contains('api_key')));
    }
  });
}
