import 'dart:math' as math;
import 'dart:typed_data';

import 'package:photo_core/src/view_geometry.dart';

/// Lowest score of what counts as a face (`docs/face-grouping.md`).
const double _lowestScore = 0.8;

/// Two finds that overlap more than this are the same face.
const double _mostOverlap = 0.3;

/// Smallest width of a face, compared to the longer side of the photo (`PEO-5`).
const double _smallestFace = 0.02;

/// Width in pixels from which on a face is not better for being larger.
const double _clearWidth = 200;

/// Side in pixels of the picture of a face that the model compares.
const int faceSide = 112;

/// Numbers that describe one find: score, left, top, width, height, and x and y of five points.
const int faceValues = 15;

/// Where the eyes, the nose and the corners of the mouth have to be in that picture: x and y of each. The model learned
/// from faces placed like this.
const List<double> _pointsWanted = [
  38.2946,
  51.6963,
  73.5318,
  51.5014,
  56.0252,
  71.7366,
  41.5493,
  92.3655,
  70.7299,
  92.2041,
];

/// A face as the model found it, in pixels of the photo it looked at.
class FaceFind {
  /// Creates it.
  const FaceFind({
    required this.score,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.points,
  });

  /// How sure the model is, up to 1.
  final double score;

  /// Left edge.
  final double left;

  /// Top edge.
  final double top;

  /// Width.
  final double width;

  /// Height.
  final double height;

  /// x and y of the right eye, left eye, nose, right and left corner of the mouth.
  final List<double> points;

  /// How well the person can be recognized for the picture on a tile, from 0 to 1 (`PEO-6`): sure, large and from the
  /// front.
  double get quality {
    final [rightEye, _, leftEye, _, nose, ...] = points;
    final distance = (leftEye - rightEye).abs();
    // From the front the nose is in the middle between the eyes.
    final aside = distance < 1 ? 1.0 : ((nose - (rightEye + leftEye) / 2) / distance).abs();
    return score * math.max(0, 1 - aside) * math.min(1, width / _clearWidth);
  }

  /// The place in a photo of [photoWidth] x [photoHeight] pixels, as parts of its sides.
  PhotoPart partOf(int photoWidth, int photoHeight) => (
    left: (left / photoWidth).clamp(0, 1),
    top: (top / photoHeight).clamp(0, 1),
    right: ((left + width) / photoWidth).clamp(0, 1),
    bottom: ((top + height) / photoHeight).clamp(0, 1),
  );

  /// How to turn, scale and move the photo so that the face is where the model expects it: six numbers, for
  /// x' = a x + b y + c and y' = d x + e y + f.
  Float64List get alignment {
    var (fromX, fromY, toX, toY) = (0.0, 0.0, 0.0, 0.0);
    for (var i = 0; i < 10; i += 2) {
      fromX += points[i] / 5;
      fromY += points[i + 1] / 5;
      toX += _pointsWanted[i] / 5;
      toY += _pointsWanted[i + 1] / 5;
    }
    var (size, along, across) = (0.0, 0.0, 0.0);
    for (var i = 0; i < 10; i += 2) {
      final (x, y) = (points[i] - fromX, points[i + 1] - fromY);
      final (wantedX, wantedY) = (_pointsWanted[i] - toX, _pointsWanted[i + 1] - toY);
      size += x * x + y * y;
      along += x * wantedX + y * wantedY;
      across += x * wantedY - y * wantedX;
    }
    if (size <= 0) throw StateError('All points of a face are the same');
    final (a, d) = (along / size, across / size);
    return Float64List.fromList([a, -d, toX - a * fromX + d * fromY, d, a, toY - d * fromX - a * fromY]);
  }
}

/// The faces among the [finds] of the model, [faceValues] numbers each, in a photo of [width] x [height] pixels. The
/// surest comes first. Doubtful, repeated and small ones are left out.
List<FaceFind> chooseFaces(Float32List finds, {required int width, required int height}) {
  if (finds.length % faceValues != 0) throw ArgumentError.value(finds.length, 'finds', 'not $faceValues numbers each');
  final smallest = _smallestFace * math.max(width, height);
  final candidates = [
    for (var i = 0; i < finds.length; i += faceValues)
      if (finds[i] >= _lowestScore && finds[i + 3] > 0 && finds[i + 4] > 0)
        FaceFind(
          score: finds[i],
          left: finds[i + 1],
          top: finds[i + 2],
          width: finds[i + 3],
          height: finds[i + 4],
          points: finds.sublist(i + 5, i + faceValues),
        ),
  ]..sort((a, b) => b.score.compareTo(a.score));
  final chosen = <FaceFind>[];
  for (final face in candidates) {
    final part = face.partOf(width, height);
    if (chosen.every((other) => overlapOf(part, other.partOf(width, height)) <= _mostOverlap)) chosen.add(face);
  }
  return [
    for (final face in chosen)
      if (face.width >= smallest) face,
  ];
}

/// The area that [a] and [b] share, compared to the area they cover together. From 0 to 1.
double overlapOf(PhotoPart a, PhotoPart b) {
  final width = math.min(a.right, b.right) - math.max(a.left, b.left);
  final height = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  if (width <= 0 || height <= 0) return 0;
  final shared = width * height;
  double area(PhotoPart part) => (part.right - part.left) * (part.bottom - part.top);
  return shared / (area(a) + area(b) - shared);
}

/// The square around a [face] with some room, for the picture on a tile (`PEO-6`). [aspectRatio] is the width of the
/// photo divided by its height. At the edge of the photo the square moves, and it is never larger than the photo.
PhotoPart squareAround(PhotoPart face, {required double aspectRatio}) {
  if (!(aspectRatio > 0)) throw ArgumentError.value(aspectRatio, 'aspectRatio', 'must be positive');
  // In units of the height of the photo.
  final (width, height) = ((face.right - face.left) * aspectRatio, face.bottom - face.top);
  final side = math.min(math.max(width, height) * 1.7, math.min(aspectRatio, 1.0));
  final (sideX, sideY) = (side / aspectRatio, side);
  final left = math.max(0.0, math.min((face.left + face.right - sideX) / 2, 1 - sideX));
  final top = math.max(0.0, math.min((face.top + face.bottom - sideY) / 2, 1 - sideY));
  return (left: left, top: top, right: math.min(1.0, left + sideX), bottom: math.min(1.0, top + sideY));
}
