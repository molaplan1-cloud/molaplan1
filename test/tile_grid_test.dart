import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/ui/tile_grid.dart';

void main() {
  test('recommended tile sizes match their content and preserve configuration', () {
    final tiles = [
      TileConfig(
        id: 'heading',
        type: TileType.value,
        title: 'Koti',
        read: {'card': 'heading', 'content': 'Welcome'},
        w2: 2,
        h2: 4,
      ),
      TileConfig(
        id: 'note',
        type: TileType.value,
        title: 'Ohje',
        read: {'card': 'markdown', 'content': 'Check the filter'},
      ),
      TileConfig(
        id: 'temperature',
        type: TileType.value,
        title: 'Lämpötila',
        unit: '°C',
        w2: 8,
        h2: 8,
      ),
      TileConfig(
        id: 'price',
        type: TileType.value,
        title: 'Sähkön hinta',
        read: {'field': 'chart'},
      ),
      TileConfig(
        id: 'slider',
        type: TileType.slider,
        title: 'Lämpötila',
      ),
      TileConfig(
        id: 'group',
        type: TileType.value,
        title: 'Valot',
        read: {'card': 'grid', 'children': ['lamp']},
        h2: 6,
      ),
    ];

    final arranged = tiles.map(recommendedTileLayout).toList();

    expect(arranged.map((tile) => tile.id), tiles.map((tile) => tile.id));
    expect((arranged[0].w2, arranged[0].h2), (fullWidthW2, 2));
    expect((arranged[1].w2, arranged[1].h2), (fullWidthW2, 4));
    expect((arranged[2].w2, arranged[2].h2), (2, 2));
    expect((arranged[3].w2, arranged[3].h2), (4, 4));
    expect((arranged[4].w2, arranged[4].h2), (4, 2));
    expect((arranged[5].w2, arranged[5].h2), (4, 6));
    expect(arranged[1].read, tiles[1].read);
    expect((tiles[0].w2, tiles[0].h2), (2, 4));
    expect((tiles[2].w2, tiles[2].h2), (8, 8));
    expect(tiles[5].read, {'card': 'grid', 'children': ['lamp']});
  });

  test('compact and showcase layouts size cards for their intended use', () {
    final tiles = [
      TileConfig(
        id: 'heading',
        type: TileType.value,
        title: 'Koti',
        read: {'card': 'heading'},
      ),
      TileConfig(
        id: 'weather',
        type: TileType.value,
        title: 'Sää',
        read: {'kind': 'weather'},
      ),
      TileConfig(
        id: 'switch',
        type: TileType.toggle,
        title: 'Valo',
      ),
      TileConfig(
        id: 'slider',
        type: TileType.slider,
        title: 'Lämpötila',
      ),
    ];

    final compact = tiles.map(compactTileLayout).toList();
    final showcase = tiles.map(showcaseTileLayout).toList();

    expect((compact[0].w2, compact[0].h2), (fullWidthW2, 2));
    expect((compact[1].w2, compact[1].h2), (4, 3));
    expect((compact[2].w2, compact[2].h2), (2, 2));
    expect((compact[3].w2, compact[3].h2), (4, 2));
    expect((showcase[0].w2, showcase[0].h2), (fullWidthW2, 2));
    expect((showcase[1].w2, showcase[1].h2), (fullWidthW2, 6));
    expect((showcase[2].w2, showcase[2].h2), (4, 3));
    expect((showcase[3].w2, showcase[3].h2), (4, 3));
    expect(compact.map((tile) => tile.id), tiles.map((tile) => tile.id));
    expect(showcase[1].read, tiles[1].read);
    expect((tiles[1].w2, tiles[1].h2), (2, 2));
  });
}
