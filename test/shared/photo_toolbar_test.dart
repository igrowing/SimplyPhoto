import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';
import 'package:simplyphoto/shared/star_icon.dart';

void main() {
  for (final (name, marks) in [
    ('no tag', PhotoMarks.none),
    ('tags', const PhotoMarks(isFavourite: false, hasOtherTags: true)),
    ('a favourite', const PhotoMarks(isFavourite: true, hasOtherTags: false)),
  ]) {
    testWidgets('3.6, GAL-11 the star of the toolbar is in one line with the icons: $name', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.bottomCenter,
            child: PhotoToolbar(
              buttons: [
                ToolbarButton(icon: Icons.share_outlined, label: 'Share', onPressed: () {}),
                ToolbarButton(icon: Icons.drive_file_move_outlined, label: 'Copy or move them', onPressed: () {}),
                ToolbarButton(
                  picture: StarIcon(marks: marks),
                  label: 'Fav./Tags',
                  onPressed: () {},
                ),
                ToolbarButton(icon: Icons.more_vert, label: 'More', onPressed: () {}),
              ],
            ),
          ),
        ),
      );
      final star = tester.getRect(find.byType(StarIcon));
      for (final icon in [Icons.share_outlined, Icons.drive_file_move_outlined, Icons.more_vert]) {
        expect(tester.getRect(find.byIcon(icon)).center.dy, star.center.dy, reason: '$icon');
      }
      expect(tester.getRect(find.text('Fav./Tags')).top, tester.getRect(find.text('Share')).top);
    });
  }
}
