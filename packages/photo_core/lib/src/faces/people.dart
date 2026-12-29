import 'package:photo_core/src/faces/face_groups.dart';
import 'package:photo_core/src/photo.dart';
import 'package:photo_core/src/photo_repository.dart';
import 'package:photo_core/src/view_geometry.dart';

/// From so many photos on a person without a name has an album (`PEO-7`).
const int smallestPersonAlbum = 5;

/// A face for a tile or a question.
class FacePicture {
  /// Creates it.
  const FacePicture({required this.photo, required this.part});

  /// The photo it is in.
  final PhotoEntry photo;

  /// The square of the upright photo that shows it.
  final PhotoPart part;

  @override
  bool operator ==(Object other) =>
      other is FacePicture &&
      other.photo.id == photo.id &&
      other.photo.modified == photo.modified &&
      other.part == part;

  @override
  int get hashCode => Object.hash(photo.id, photo.modified, part);
}

/// What the library knows about a person (18.5).
class PersonContent {
  /// Creates it.
  const PersonContent({
    required this.person,
    required this.name,
    required this.count,
    required this.bytes,
    required this.newest,
    required this.isClear,
    required this.face,
    this.isHidden = false,
  });

  /// The internal number (`PEO-4`).
  final int person;

  /// What the user calls the person, `null` without a name.
  final String? name;

  /// Number of photos that are shown.
  final int count;

  /// Storage these photos use.
  final int bytes;

  /// Date of the newest one in milliseconds.
  final int newest;

  /// Whether the faces are clearly those of one person ([isClearPerson]).
  final bool isClear;

  /// The picture the user chose (`PEO-24`), otherwise the best one.
  final FacePicture face;

  /// Whether the user hid the album (`PEO-23`).
  final bool isHidden;
}

/// The [persons] who have an album (`PEO-7`, `PEO-18`, `PEO-23`).
List<PersonContent> personsWithAlbum(List<PersonContent> persons) => [
  for (final person in persons)
    if (!person.isHidden &&
        (person.name == null ? person.count >= smallestPersonAlbum && person.isClear : person.count > 0))
      person,
];

/// The faces the user can choose the picture of a person from (`PEO-24`).
class FaceChoice {
  /// Creates it.
  const FaceChoice({required this.faces, required this.chosen});

  /// One face for each photo that is shown, the best one first. The app takes that one by itself.
  final List<FacePicture> faces;

  /// The one of [faces] the user chose, `null` while the app chooses.
  final FacePicture? chosen;
}

/// Two persons who may be the same (`PEO-10`, `PEO-19`).
class PersonQuestion {
  /// Creates the question.
  const PersonQuestion({
    required this.person,
    required this.other,
    required this.faces,
    required this.otherFaces,
    this.otherName,
  });

  /// Who stays if they are the same.
  final int person;

  /// Who would go into [person].
  final int other;

  /// Some faces of [person].
  final List<FacePicture> faces;

  /// Some faces of [other].
  final List<FacePicture> otherFaces;

  /// How [other] is called, if [person] has no name and would get this one.
  final String? otherName;
}

/// The persons in the photos of the library (18.5). A part of the [PhotoRepository], whose changes it fires.
abstract interface class PeopleLibrary {
  /// Whether persons are shown and found. Their data is kept while they are not (`PEO-15`).
  abstract bool isShown;

  /// All persons with photos that are shown.
  Future<List<PersonContent>> contents();

  /// Whether there is any face data to delete.
  Future<bool> hasData();

  /// Deletes all faces, persons and names (`PEO-15`).
  Future<void> deleteAll();

  /// Stores the faces of a photo, unless its file changed meanwhile. Faces it had before keep their person.
  Future<void> save(LabelJob job, List<FoundFace> faces);

  /// Counts a failed attempt. After `labelAttempts` the photo is skipped (`AUT-15`).
  Future<void> countFailure(LabelJob job);

  /// Has the faces of all photos looked for again. Names and corrections stay (`PEO-14`).
  Future<void> scanAgain();

  /// Finds the persons of the faces that were saved since the last time (`PEO-4`).
  Future<void> group();

  /// Gives [person] a [name], or takes it away with `null` or a blank one (`PEO-9`).
  Future<void> setName(int person, String? name);

  /// The question whether [person] is another one who is called [name] already, `null` if nobody is (`PEO-10`).
  Future<PersonQuestion?> sameName(int person, String name);

  /// The question whether somebody else is [person], `null` if nobody resembles them (`PEO-19`). Both have an album with
  /// at least [smallestPersonAlbum] photos, and not both have a name.
  Future<PersonQuestion?> resembling(int person);

  /// The user says that all [persons] are the same (`PEO-10`, `PEO-19`, `PEO-20`). The first keeps its
  /// number and its name. Without one it gets the first name of the others. The picture chosen for the album whose name
  /// stays is kept, otherwise the first one chosen (`PEO-24`).
  Future<void> merge(List<int> persons);

  /// The user says that they are not. They are not asked about again (`PEO-19`).
  Future<void> keepApart(PersonQuestion question);

  /// The user says that the faces of each of [persons] do not belong together (`PEO-22`). They never form a group again,
  /// but may join persons they resemble. Returns how to take that back.
  Future<Future<void> Function()> scatter(List<int> persons);

  /// Hides the albums of [persons], or shows them again (`PEO-23`). Their photos stay visible.
  Future<void> setHidden(List<int> persons, {required bool isHidden});

  /// The faces of [person] to choose from (`PEO-24`).
  Future<FaceChoice> facesOf(int person);

  /// Makes the face of [person] in [photo] their picture, or lets the app choose again with `null` (`PEO-24`). Throws a
  /// [FormatException] if they are not in that photo any more.
  Future<void> setMainFace(int person, PhotoId? photo);

  /// Takes [photos] out of the album of [person] for good (`PEO-11`).
  Future<void> remove(int person, List<PhotoId> photos);

  /// Takes back [remove].
  Future<void> putBack(int person, List<PhotoId> photos);
}
