import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_core/photo_core.dart';
import 'package:simplyphoto/app/app.dart';
import 'package:simplyphoto/app/gallery_screen.dart';
import 'package:simplyphoto/features/editor/properties_screen.dart';
import 'package:simplyphoto/features/map/map_picker_screen.dart';
import 'package:simplyphoto/features/viewer/viewer_screen.dart';
import 'package:simplyphoto/shared/photo_toolbar.dart';

import '../fakes.dart';
import 'fake_services.dart';

/// A photo of another app in `Pictures/Trip`.
ForeignFile file(String name, {bool isStored = true}) => ForeignFile(
  uri: 'content://other/$name',
  name: name,
  mimeType: 'image/jpeg',
  volume: isStored ? 'external_primary' : null,
  path: isStored ? 'Pictures/Trip/$name' : null,
);

void main() {
  late FakePhotos photos;
  late FakeRequests requests;

  Future<void> start(WidgetTester tester, AppRequest? request, {FakeAccess? access, FakePinning? pinning}) async {
    requests = FakeRequests(request);
    final services = await fakeServices(photos, requests: requests, access: access, pinning: pinning);
    await tester.pumpWidget(SimplyPhotoApp(services: Future.value(services)));
    await tester.pumpAndSettle();
  }

  setUp(() => photos = FakePhotos(5)..videos = {});

  ViewerScreen viewer(WidgetTester tester) => tester.widget<ViewerScreen>(find.byType(ViewerScreen));

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  /// Leaves the viewer without a waiting timer.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
  }

  ToolbarButton button(WidgetTester tester, String label) => tester
      .widgetList<ToolbarButton>(find.descendant(of: find.byType(ViewerScreen), matching: find.byType(ToolbarButton)))
      .firstWhere((button) => button.label == label);

  testWidgets('VIE-22 an opened photo is shown with the others of its folder, and Back returns to the other app', (
    tester,
  ) async {
    photos.paths['Pictures/Trip/a.jpg'] = 3;
    await start(tester, ViewPhoto(file('a.jpg'), PhotoKind.image));
    expect(viewer(tester).index, 2);
    expect(viewer(tester).list.length, 5);
    expect(viewer(tester).source, isA<AlbumPhotos>());
    expect(requests.left, 0);
    await back(tester);
    expect(find.byType(ViewerScreen), findsNothing);
    expect(requests.left, 1);
    await finish(tester);
  });

  testWidgets('VIE-23 a photo that is not in the library is shown while its folder is read', (tester) async {
    await start(tester, null);
    photos.onReadFolder = (folder) => photos.paths['${folder.path}/new.jpg'] = 4;
    requests.sent.add(ViewPhoto(file('new.jpg'), PhotoKind.image));
    await tester.pumpAndSettle();
    expect(find.text('New photos of this folder are being read.'), findsOneWidget);
    // It is there now, and the other one is gone.
    expect(find.byType(ViewerScreen, skipOffstage: false), findsOneWidget);
    expect(viewer(tester).index, 3);
    expect(requests.left, 0);
    await back(tester);
    expect(requests.left, 1);
    await finish(tester);
  });

  testWidgets('VIE-23 a photo from elsewhere can be seen and shared, but not changed', (tester) async {
    await start(tester, ViewPhoto(file('mail.jpg', isStored: false), PhotoKind.image));
    expect(viewer(tester).list.length, 1);
    expect(button(tester, 'Fav./Tags').onPressed, isNull);
    expect(button(tester, 'Map').onPressed, isNull);
    expect(button(tester, 'Delete').onPressed, isNull);
    expect(button(tester, 'Share').onPressed, isNotNull);
    expect(button(tester, 'Edit').onPressed, isNotNull);
    await tester.tap(find.text('More').hitTestable());
    await tester.pumpAndSettle();
    final disabled = [
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
        if (!tile.enabled) (tile.title! as Text).data,
    ];
    expect(disabled, ['Rename', 'Copy', 'Move', 'Set tags', 'Edit properties']);
    await finish(tester);
  });

  testWidgets('VIE-24 a folder or pattern opens the gallery', (tester) async {
    await start(tester, OpenFolder(pattern: '/Pictures/Trip/*'));
    final gallery = tester.widget<GalleryScreen>(find.byType(GalleryScreen));
    expect((gallery.source as FilteredPhotos).filter, const PhotoFilter(place: '/Pictures/Trip/%'));
    await back(tester);
    expect(requests.left, 1);
  });

  testWidgets('VIE-25 a photo that is not found is named', (tester) async {
    await start(tester, const MissingFile('gone.jpg'));
    expect(find.textContaining('“gone.jpg” was not found'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(requests.left, 1);
  });

  testWidgets('EXT-2 invalid data leads to a message', (tester) async {
    await start(tester, const RefusedRequest('text.txt'));
    expect(find.textContaining('“text.txt” is no photo'), findsOneWidget);
  });

  testWidgets('15.1 the properties of a photo can be edited, but not of one from elsewhere', (tester) async {
    photos.paths['Pictures/Trip/a.jpg'] = 2;
    await start(tester, EditPhoto(file('a.jpg')));
    expect(find.byType(PropertiesScreen), findsOneWidget);
    await back(tester);
    expect(requests.left, 1);
    requests.sent.add(EditPhoto(file('mail.jpg', isStored: false)));
    await tester.pumpAndSettle();
    expect(find.byType(PropertiesScreen), findsNothing);
    expect(find.textContaining('stored on this phone'), findsOneWidget);
  });

  testWidgets('ALB-6 an album file is shown as a gallery or map in its order', (tester) async {
    await start(tester, null);
    const album = ForeignFile(uri: 'content://other/1', name: 'Trips.spalbum');
    const order = SortOrder(SortField.name, descending: false);
    requests.text = encodeSavedAlbum(const PhotoFilter(withTags: ['Pets']), order);
    requests.sent.add(const OpenAlbum(album));
    await tester.pumpAndSettle();
    expect(find.text('Trips'), findsOneWidget);
    await tester.tap(find.text('Gallery'));
    await tester.pumpAndSettle();
    final gallery = tester.widget<GalleryScreen>(find.byType(GalleryScreen));
    expect(gallery.startOrder, order);
    expect(gallery.title, 'Trips');
    await back(tester);
    expect(requests.left, 1);
  });

  testWidgets('ALB-6 unknown content of an album file is refused', (tester) async {
    await start(tester, null);
    requests.text = 'select *';
    requests.sent.add(const OpenAlbum(ForeignFile(uri: 'content://other/1', name: 'Trips.spalbum')));
    await tester.pumpAndSettle();
    expect(find.textContaining('“Trips.spalbum” is no album'), findsOneWidget);
  });

  testWidgets('MAP-27 a position is shown on the map with its name', (tester) async {
    await start(tester, const ViewPlace(GeoPosition(43.32, 11.33, zoom: 12, name: 'Siena')));
    expect(find.byType(MapPickerScreen), findsOneWidget);
    expect(find.text('Siena'), findsOneWidget);
    expect(find.text('OK'), findsNothing);
    await back(tester);
    expect(requests.left, 1);
  });

  testWidgets('MAP-27 a place that is not known is named', (tester) async {
    await start(tester, const ViewPlace(GeoSearch('Atlantis')));
    expect(find.textContaining('“Atlantis”'), findsOneWidget);
  });

  testWidgets('PRM-1 whoever opens a photo is not asked anything', (tester) async {
    photos.paths['Pictures/Trip/a.jpg'] = 1;
    final access = FakeAccess(const AccessState(sdk: 36));
    await start(tester, ViewPhoto(file('a.jpg'), PhotoKind.image), access: access);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(ViewerScreen), findsOneWidget);
    await finish(tester);
  });

  testWidgets('VIE-22 a second photo takes the place of the first', (tester) async {
    photos.paths.addAll({'Pictures/Trip/a.jpg': 1, 'Pictures/Trip/b.jpg': 2});
    await start(tester, ViewPhoto(file('a.jpg'), PhotoKind.image));
    requests.sent.add(ViewPhoto(file('b.jpg'), PhotoKind.image));
    await tester.pumpAndSettle();
    expect(find.byType(ViewerScreen, skipOffstage: false), findsOneWidget);
    expect(viewer(tester).index, 1);
    expect(requests.left, 0);
    await back(tester);
    expect(requests.left, 1);
    await finish(tester);
  });

  testWidgets('NAV-2 the app stays if the user opened it meanwhile', (tester) async {
    photos.paths['Pictures/Trip/a.jpg'] = 1;
    await start(tester, ViewPhoto(file('a.jpg'), PhotoKind.image));
    requests.sent.add(null);
    await tester.pumpAndSettle();
    await back(tester);
    expect(find.byType(ViewerScreen), findsNothing);
    expect(requests.left, 0);
    await finish(tester);
  });

  testWidgets('PIN-3 nothing is opened while the app is pinned', (tester) async {
    final pinning = FakePinning();
    await start(tester, null, pinning: pinning);
    pinning.pin(isPinned: true);
    await tester.pumpAndSettle();
    requests.sent.add(EditPhoto(file('a.jpg')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(requests.left, 0);
  });
}
