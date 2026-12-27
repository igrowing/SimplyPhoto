import 'package:photo_core/src/map/map_camera.dart';
import 'package:photo_core/src/places/place_list.dart';

/// Asks the place list (`AUT-26`), without holding up the caller and without the internet.
abstract interface class PlaceFinder {
  /// The language of the names, as a tag such as `pt-BR` (`AUT-21`).
  abstract String language;

  /// Fires after [language] changed.
  Stream<void> get renamed;

  /// Which list this is. The numbers of the towns are valid for one list only.
  Future<String> stamp();

  /// For each of [photos] the number of the nearest town, `null` if none is near.
  Future<List<int?>> nearestTowns(PhotoPositions photos);

  /// The names of the [towns] in the [language], or in English.
  Future<List<PlaceNames>> namesOfTowns(List<int> towns, {bool isEnglish = false});

  /// Makes the list ready for [search], which takes a moment the first time.
  Future<void> prepareSearch();

  /// The places called [text], the best first (`MAP-13`).
  Future<List<PlaceHit>> search(String text, {required int limit});
}
