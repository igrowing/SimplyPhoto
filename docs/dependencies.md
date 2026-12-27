# Dependencies

Each package with the reason for it (NFR-25). All versions are pinned.

| Package | Version | License | Reason |
| --- | --- | --- | --- |
| `intl` | 0.20.3 | BSD-3 | Plurals, dates and numbers; required by Flutter's generated texts, version set by the SDK |
| `logging` | 1.3.0 | BSD-3 | One logger per class; from the Dart team, no dependencies, all platforms |
| `maplibre` | 0.5.0 | BSD-3 | Draws the map with MapLibre Native, whose vector maps stay sharp and light; from the MapLibre organization, also for desktop. Young: if it is given up, `maplibre_gl` can take its place behind `MapSurface`. Not `flutter_map`, whose `vector_map_tiles` is discontinued. Goes online only for the map style, tiles, fonts and signs of OpenFreeMap, while a map is open |
| `path` | 1.9.1 | BSD-3 | Joins and splits paths; from the Dart team, pure Dart, all platforms |
| `sqlite3` | 3.9.4 | MIT | SQLite itself, bundled, so every phone has the same version; all platforms including desktop |
| `sqlite_async` | 0.14.8 | MIT | Runs SQLite away from the UI isolate, reads while writing, and schema upgrades. Chosen over `sqflite`, which has no bundled SQLite and no parallel reads, and over `drift`, which needs code generation |
| `video_player` | 2.14.1 | BSD-3 | Plays videos with the player of the system (Media3 on Android, AVPlayer on iOS); from the Flutter team. Not for Windows and Linux. Chosen over `media_kit`, which has them but brings `libmpv` under the LGPL |
| `xml` | 7.1.0 | MIT | Reads XMP; pure Dart, loads nothing from the internet. The last version for this Dart |
| `flutter_lints` (dev) | 6.0.0 | BSD-3 | Flutter's recommended lints |
| `test` (dev) | 1.31.1 | BSD-3 | Tests of `photo_core` without a device; version matches `flutter_test` |

## Done without a package

| Need | Instead of | Reason |
| --- | --- | --- |
| EXIF and XMP | EXIF packages | A small reader of our own in `photo_core`, tested against damaged files; writing follows with the same rules |
| Permissions, media index, previews | `permission_handler`, `photo_manager` | About 300 lines of Kotlin; the rules stay in Dart, and nothing unused is added |
| Position, street, map app | `geolocator`, `geocoding`, `map_launcher` | One small Kotlin class with `LocationManager` and `Geocoder`, no Play services |
| Place search | Online geocoders | A list of our own from GeoNames, works offline (MAP-5) |
| State | State management packages | `ChangeNotifier` does the job (`agents.md`, 1) |

## Data

Both must be named in the credits of the About screen (stage 12).

| Data | License | Use |
| --- | --- | --- |
| GeoNames | CC BY 4.0 | `assets/places.bin.gz`, made by `tool/make_places.dart`. `assets/places.txt` holds the date of the download |
| OpenFreeMap, OpenMapTiles, OpenStreetMap | Terms of OpenFreeMap; CC BY 4.0; ODbL | Map images, credited on every map |
