import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Shows that the app has no way to the internet but the two of PRD-2: the maps and the address service.
void main() {
  Iterable<(String, String)> sources(String folder, String type) =>
      Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith(type))
          .map((file) => (p.split(file.path).join('/'), file.readAsStringSync()));

  final dart = [...sources('lib', '.dart'), ...sources('packages/photo_core/lib', '.dart')];
  final kotlin = sources('android/app/src/main', '.kt').toList();

  List<String> filesWith(Iterable<(String, String)> files, Pattern pattern) => [
    for (final (name, text) in files)
      if (text.contains(pattern)) name,
  ];

  test('NFR-12 only the map has the address of a server, and "About" links for the browser', () {
    // The names of XML formats look like addresses.
    final servers = RegExp(r'https?://(?!ns\.adobe\.com|ns\.google\.com/photos/|www\.w3\.org|purl\.org)');
    expect(
      filesWith(dart, servers),
      unorderedEquals(['lib/platform/map_surface.dart', 'lib/features/about/about_links.dart']),
    );
    // The links are passed on to the browser, and to nothing else (ABO-4).
    expect(filesWith(dart, 'AboutLinks.'), everyElement(startsWith('lib/features/about/')));
    expect(filesWith(dart, RegExp(r'openPage\((?:Uri )?page\)')), isNotEmpty);
    final addresses = RegExp(r"https?://[^/'\s]+")
        .allMatches(dart.firstWhere((file) => file.$1 == 'lib/platform/map_surface.dart').$2);
    expect({for (final address in addresses) address[0]}, {'https://tiles.openfreemap.org'});
    expect(filesWith(kotlin, RegExp('https?://')), isEmpty);
  });

  test('NFR-12 nothing in the app opens a connection itself', () {
    final dartTools = RegExp(r'\b(HttpClient|WebSocket|RawSocket|SecureSocket|Socket|NetworkImage|Image\.network)\b');
    expect(filesWith(dart, dartTools), isEmpty);
    final kotlinTools = RegExp(r'\b(URLConnection|openConnection|Socket|OkHttp\w*|WebView|DownloadManager)\b');
    expect(filesWith(kotlin, kotlinTools), isEmpty);
  });

  test('NFR-12, AUT-22 the address service is used only behind the setting', () {
    expect(filesWith(kotlin, RegExp(r'\bGeocoder\(')), [endsWith('PlacesChannel.kt')]);
    expect(filesWith(dart, RegExp(r'\.streetAt\(')), ['lib/shared/address_lookup.dart']);
    expect(filesWith(dart, RegExp(r'\bAndroidAddressService\(\),')), ['lib/app/services.dart']);
  });

  test('NFR-12 every package that may go online is known', () {
    // The map with its two helpers, and what the test tools bring.
    const known = {'maplibre', 'http', 'url_launcher', 'web_socket_channel'};
    const online = {
      'dio',
      'http',
      'url_launcher',
      'maplibre',
      'web_socket_channel',
      'grpc',
      'google_fonts',
      'cached_network_image', //
      'sentry', 'sentry_flutter', 'firebase_core', 'firebase_analytics', 'firebase_crashlytics', 'webview_flutter',
    };
    final packages = RegExp(
      r'^  (\w+):$',
      multiLine: true,
    ).allMatches(File('pubspec.lock').readAsStringSync()).map((match) => match[1]);
    expect(packages.where(online.contains).toSet().difference(known), isEmpty);
  });
}
