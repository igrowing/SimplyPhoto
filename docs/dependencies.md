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
| `analyzer` (dev) | 13.3.0 | BSD-3 | Finds classes and methods for the coverage report (`tool/coverage_report.dart`); from the Dart team, was already there with `test` |
| `flutter_lints` (dev) | 6.0.0 | BSD-3 | Flutter's recommended lints |
| `test` (dev) | 1.31.1 | BSD-3 | Tests of `photo_core` without a device; version matches `flutter_test` |

## Android libraries

| Library | Version | License | Reason |
| --- | --- | --- | --- |
| `pl_mpeg` (source in `android/app/src/main/cpp`) | c871f2b, 2025-12-30 | MIT | Reads, shows and plays MPEG-1 videos with MP2 sound, which neither Android nor Media3 can. One C file, small, also usable on iOS. Changed: damaged files made it read and write outside its memory; each change is marked with `SimplyPhoto:`. Keep them when upgrading, and try damaged files with `mpeg_file.h`, which needs no Android. Chosen over `libmpeg2` of Android (Apache 2.0), which has neither sound nor the reading of the file, and over FFmpeg (LGPL). MPEG-2 is still not played |
| `androidx.media3:media3-exoplayer` | 1.9.2 | Apache 2.0 | Plays AVI videos and reads them for preview and details. It is the library `video_player` brings anyway, so the app does not grow; `video_player` offers no way to correct the sound of AVI files, which is often cut in the middle of MP3 frames (`AviExtractor.kt`). Always the version of `video_player_android`: raise both together |
| `com.google.ai.edge.litert:litert` | 2.5.0 | Apache 2.0 | Runs the models for labels (AUT-6) and faces (PEO-16) on the phone, about 0.07 s and 0.08 s per photo on an emulator without reading the photo. The successor of TensorFlow Lite, from Google, also for iOS and desktop. Works offline and needs no Play services. Chosen over ONNX Runtime, which adds 13.7 MB per phone instead of 2.6 MB (compressed) |

## Done without a package

| Need | Instead of | Reason |
| --- | --- | --- |
| EXIF and XMP | EXIF packages | A small reader of our own in `photo_core`, tested against damaged files; writing follows with the same rules |
| Permissions, media index, previews | `permission_handler`, `photo_manager` | About 300 lines of Kotlin; the rules stay in Dart, and nothing unused is added |
| Position, street, map app | `geolocator`, `geocoding`, `map_launcher` | One small Kotlin class with `LocationManager` and `Geocoder`, no Play services |
| Place search | Online geocoders | A list of our own from GeoNames, works offline (MAP-5) |
| Work while the app is closed | `workmanager` | Android's `JobScheduler` does all that AUT-13 needs in one small Kotlin class, and nothing else is started |
| State | State management packages | `ChangeNotifier` does the job (`agents.md`, 1) |

## Data

All are named in the credits of the About screen (`lib/features/about`). Add new data there in the same change.

| Data | License | Use |
| --- | --- | --- |
| GeoNames | CC BY 4.0 | `assets/places.bin.gz`, made by `tool/make_places.dart`. `assets/places.txt` holds the date of the download |
| TinyCLIP ViT-8M/16 | MIT | `assets/labels.tflite` and the word vectors in `assets/labels.bin`, made by `assets-source/make_labels.py` from the public weights. The words in `assets-source/labels.txt` are our own |
| YuNet, `2023mar` | MIT | Finds faces: `assets/find_faces.tflite`, made by `assets-source/make_faces.py` from the file in OpenCV Zoo. Chosen over BlazeFace in a trial (`docs/face-grouping.md`) |
| SFace, `2021dec` | Apache 2.0 | Compares faces: `assets/compare_faces.tflite` with 8-bit weights, made by the same script. Its publishers do not name the photos it learned from; the owner accepts that for a free app |
| Open Images V7 | Labels CC BY 4.0, photos CC BY 2.0 | Only on the computer of the developer, to find how sure the model must be of each word. Neither photos nor labels are in the app |
| OpenFreeMap, OpenMapTiles, OpenStreetMap | Terms of OpenFreeMap; CC BY 4.0; ODbL | Map images, credited on every map |
