import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:photo_core/photo_core.dart';

/// Work on the place list. Runs on another isolate, so it may only use what can be sent there.
typedef _Work = Object? Function(PlaceList places);

/// [PlaceFinder] with the list shipped with the app. It is kept on an isolate of its own while it is used.
class PlaceService implements PlaceFinder {
  /// Creates the service. Nothing is loaded until the first question.
  PlaceService({required this._language, this._assets, this._idleTime = const Duration(minutes: 1)});

  final AssetBundle? _assets;

  /// The list takes memory, so it goes when nobody asked for so long.
  final Duration _idleTime;

  AssetBundle get _bundle => _assets ?? rootBundle;

  Future<SendPort>? _port;
  Isolate? _isolate;
  Timer? _idleTimer;
  int _open = 0;
  final _renamed = StreamController<void>.broadcast();

  @override
  String get language => _language;
  String _language;
  @override
  set language(String value) {
    if (value == _language) return;
    _language = value;
    _renamed.add(null);
  }

  @override
  Stream<void> get renamed => _renamed.stream;

  @override
  Future<String> stamp() async => (await _bundle.loadString('assets/places.txt')).trim();

  Future<SendPort> _start() async {
    final data = await _bundle.load('assets/places.bin.gz');
    final answer = ReceivePort();
    try {
      final file = TransferableTypedData.fromList([Uint8List.sublistView(data)]);
      _isolate = await Isolate.spawn(_run, (answer.sendPort, file), debugName: 'places', onError: answer.sendPort);
      return switch (await answer.first) {
        final SendPort port => port,
        final failure => throw StateError('The place list could not be read: $failure'),
      };
    } finally {
      answer.close();
    }
  }

  static void _run((SendPort, TransferableTypedData) message) {
    final (answer, file) = message;
    final bytes = gzip.decode(file.materialize().asUint8List());
    final places = PlaceList.decode(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));
    final questions = ReceivePort();
    answer.send(questions.sendPort);
    questions.listen((message) {
      final (SendPort answer, _Work work) = message as (SendPort, _Work);
      try {
        answer.send((work(places),));
      }
      // The other isolate must get an answer, whatever happened.
      // ignore: avoid_catches_without_on_clauses
      catch (e, s) {
        answer.send(('$e', '$s'));
      }
    });
  }

  Future<T> _ask<T>(T Function(PlaceList places) work) async {
    _idleTimer?.cancel();
    _open++;
    try {
      final starting = _port ??= _start();
      final SendPort port;
      try {
        port = await starting;
      } on Object {
        // The next question tries it again.
        if (_port == starting) _port = null;
        rethrow;
      }
      final answer = ReceivePort();
      port.send((answer.sendPort, work));
      return switch (await answer.first) {
        (final T result,) => result,
        (final String error, final String trace) => throw StateError('The place list failed: $error\n$trace'),
        final other => throw StateError('Not an answer: $other'),
      };
    } finally {
      _open--;
      if (_open == 0) _idleTimer = Timer(_idleTime, _stop);
    }
  }

  void _stop() {
    _isolate?.kill();
    _isolate = null;
    _port = null;
  }

  // The questions are made in static methods, as a closure would take this object along to the other isolate.

  static List<int?> Function(PlaceList) _nearest(Float64List latitudes, Float64List longitudes) =>
      (places) => [for (var i = 0; i < latitudes.length; i++) places.nearestTown(latitudes[i], longitudes[i])];

  static List<PlaceNames> Function(PlaceList) _names(List<int> towns, String tag) => (places) {
    final language = placeLanguage(tag, places.languages);
    return [for (final town in towns) places.namesOfTown(town, language)];
  };

  static List<PlaceHit> Function(PlaceList) _search(String text, String tag, int limit) =>
      (places) => places.search(text, language: placeLanguage(tag, places.languages), limit: limit);

  @override
  Future<List<int?>> nearestTowns(PhotoPositions photos) => _ask(_nearest(photos.latitudes, photos.longitudes));

  @override
  Future<List<PlaceNames>> namesOfTowns(List<int> towns, {bool isEnglish = false}) =>
      _ask(_names(towns, isEnglish ? 'en' : _language));

  @override
  Future<void> prepareSearch() => _ask(_search('zzz', _language, 1));

  @override
  Future<List<PlaceHit>> search(String text, {required int limit}) => _ask(_search(text, _language, limit));

  /// Frees the memory.
  Future<void> dispose() async {
    _idleTimer?.cancel();
    _stop();
    await _renamed.close();
  }
}
