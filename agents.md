# AGENTS.md - Project Context & Operational Rules for AI Agents

This file gives autonomous agents the architectural context, coding standards and
verification workflow for **SimplyPhoto**, a Flutter gallery app for Android and iOS,
written from scratch. Read all of it before you start any task.

App name: **SimplyPhoto**. Android application id and iOS bundle identifier:
`com.simplytools.simplyphoto`. Test builds add `.debug`.

What the app must do is in [requirements.md](requirements.md). Read the sections your task
touches before you write code. Its rules are binding. Where it says **[DECIDE]**, ask; do
not choose silently.

---

## 0. Clean-Room Rule

The app is published under the **MIT license**. It replaces an older Java app under the
GPL, and must not be derived from it. This rule comes before all others:

* **Never open, search, quote or translate the source of the old app** (SimplyPhotos,
  APhotoManager, "k3b"), in this session or through a subagent, a web search or a git
  history. That includes its texts, translations, help pages, wiki, icons and tests.
* If you have already read that source in the current session, say so and do not write
  code for this project in that session.
* `requirements.md` is the only bridge between the two apps. If it is unclear, ask for a
  clearer requirement. Do not look up "how the old app did it".
* **Exception:** the image recognition assets, which are not from the GPL app: the TinyCLIP
  model (MIT), the project owner's word list and word vectors, and the script that
  creates them.
* **Place list:** generate it anew from the GeoNames downloads (CC BY 4.0) with a script of
  this project. Do not copy the list or the script of the old app.
* Every dependency, icon, font, data file and model needs a license that MIT allows: MIT,
  BSD, Apache 2.0, ISC and similar for code; CC BY and ODbL for data, with credit. No GPL
  or LGPL. Add each one to the credits of the About screen in the same change.

---

## 1. Project Overview & Architecture Blueprint

### Package and Layer Convention

The project is a Dart workspace. Respect the package boundaries, and do not mix business
logic with UI code:

* `packages/photo_core`: **domain and core logic. Pure Dart, no Flutter and no plugin
  dependencies.** This holds the photo metadata model, the EXIF/XMP readers and writers,
  file naming and conflict rules, filter and sort objects, tags, place
  search, word collection and map pin merging. Logic that can be written without
  `package:flutter` belongs here, where plain `dart test` can test it.
* `lib/data`: repository implementations and data sources (system photo library, local
  SQLite library, preferences), and the mapping between rows and domain objects.
* `lib/platform`: adapters from the core to the platform: file access, permissions, media
  scanner, sharing, incoming requests, background tasks, notifications. Kotlin and Swift
  code lives in `android/` and `ios/` behind these adapters, and stays as thin as possible.
* `lib/features/<feature>`: presentation: screens, widgets and their controllers, one
  folder per feature (`gallery`, `viewer`, `search`, `map`, `tags`, ...). A feature does not
  import from another feature. What two features share moves to `lib/shared`.
* `lib/l10n`: texts.

Dependencies point one way: `features` → interfaces of `photo_core` ← `data`, `platform`.

### Core Design Patterns

* **Single data-access entry point:** all photo reads and writes go through one
  `PhotoRepository` interface, defined in `photo_core`. Never query the system photo library or
  the SQLite database from a widget or controller. The repository keeps both in step, and
  code that bypasses it puts them out of sync.
* **A photo is identified by an opaque id, not by its path.** On iOS photos have no path. Code
  outside `lib/data` and `lib/platform` must not build, split or compare paths to identify
  a photo.
* **Service wiring:** there is no DI framework. Long-lived services (repository, library
  updater, auto-tagger, image cache, task queue) are created once, in one place, at the
  start of the app (`lib/app/services.dart`), and handed down through constructors or
  one `InheritedWidget`. Never create a long-lived service inside a widget or controller, and do not
  add global singletons.
* **State:** a screen's state lives in a controller (`ChangeNotifier` or `ValueNotifier`)
  without `BuildContext`, so it can be tested without widgets. Do not add a state management
  package unless the project owner asks for it.
* **Platform abstraction:** keep differences between platforms and versions in one adapter
  per concern in `lib/platform`, not in scattered `Platform.isAndroid`, `Platform.isIOS` or
  SDK version checks inside features. Features ask for a *capability* ("can rename files"),
  not for a platform. Write the decision logic as a pure function that a plain test can
  cover.
* **Ready for desktop:** Windows, Linux and macOS may follow. Do not build for them now. But
  when two packages are equally good, take the one that also supports desktop, and name it
  in your summary if the chosen one does not.
* **Serializable filters:** a filter travels between screens, preferences and album files
  as one versioned, serializable value object from `photo_core`. Extend that object
  instead of building SQL in the UI.
* **Collections and tools are strictly separate.** A *collection* is any way photos are grouped
  (tab, album, folder). A *tool* is something the user does with photos or with a gallery
  (search, sort, share). Tabs and albums hold collections only, toolbars and menus hold tools
  only. If the project owner asks to put a collection into a toolbar, or a tool among the
  collections, do not comply: remind them of this rule and propose the right place.
  Details: `requirements.md`, 3.2.
* **Reserved word:** "category" is only a word for talking about the tabs. It never appears on
  the screen.

---

## 2. Non-Negotiable Coding Standards & Modern Syntax

### Anti-Hallucination & Modern API Rules

Use APIs that exist in this project's real toolchain. The Flutter and Dart versions are in
`pubspec.yaml`, the exact package versions in `pubspec.lock`. Android: `minSdk 29`
(Android 10). iOS: the deployment target in `ios/`. Do not trust your memory of an API: look
it up in the resolved package source or its documentation for *that* version.

* **No outdated Flutter examples** from training data. For instance use `PopScope`, not
  `WillPopScope`; `WidgetStateProperty`, not `MaterialStateProperty`; `Color.withValues`,
  not `withOpacity`; `TextScaler`, not `textScaleFactor`; `View.of(context)`, not the
  global `window`.
* **Do not invent packages.** Before adding one, check on pub.dev that it exists, is
  maintained, supports Android and iOS, and has a permitted license (section 0). One
  package per concern: never add a second one for something the project already has.
* **Only modern, efficient dependencies:** current stable releases, actively maintained, not
  deprecated or discontinued. Compare candidates by speed, memory use and app size, and record the
  choice with its reason in `docs/dependencies.md`. Do not take a library because the old app
  used one like it. If Flutter or Dart does the job well, add no package.
* **No backup and no migration code:** the app has neither a backup function nor a reader for
  files of the old app. Do not add them.
* **Files that leave the app:** hand them to other apps only through the sharing adapter
  in `lib/platform`, as content with temporary permission, never as raw paths.
* **Storage:** never hard-code paths such as `/sdcard` or `/storage/emulated/0`. Go through
  the file access adapter. Use `package:path` to join and split paths.
* **No private APIs:** no imports from another package's `src/` folder, no reflection on
  hidden Android classes, no private iOS selectors.
* **Background work:** never do disk, database, EXIF or image-decode work on the UI isolate.
  Use the asynchronous APIs, and `Isolate.run` or a long-lived isolate for heavy work. An
  `async` function does not make heavy computing leave the UI isolate.
* **`BuildContext` after `await`:** check `context.mounted` before using it. Do not store a
  context.
* **Release resources:** `dispose` every controller, focus node, animation and stream
  subscription that the class created.
* **Large collections:** build lists and grids lazily (`builder` constructors), decode
  images at the size they are shown, and never load all photos into memory at once.
* **Responsive layouts:** never branch on "phone" vs "tablet", on the platform or on raw
  display metrics. Use the space the widget really gets (`LayoutBuilder`, slivers) and
  `MediaQuery.sizeOf` breakpoints for whole screens. Use directional insets and alignment
  (`EdgeInsetsDirectional`), as Arabic and Hebrew are written
  from right to left.
* **Immutability:** value objects are immutable: `final` fields, `const` constructors, `==`
  and `hashCode`. Use records and `sealed` classes with exhaustive `switch` where they fit.

### Internet and Privacy Rules

* The app may go online for two purposes only: map images from OpenFreeMap, while a map
  is open; and the address of the photo whose details are open, from the phone's own address
  service, unless the user switched that off (`requirements.md`, 18.4). Never look up addresses in
  bulk or in the background. Do not add any other request, analytics, crash reporting service
  or remote configuration. Crash reports stay on the phone (`STA-6` to `STA-8`).
* The same holds for packages and system services that may go online on the app's behalf,
  such as fonts loaded at runtime. Check a new package for that before adding it.
* A change to what the app sends needs the owner's consent, and a change of the privacy
  statement (`ABO-7`) in the same commit.

### Code Style & Formatting Constraints

* **Style:** `dart format` decides. 2-space indentation, lines within **120 characters**
  (`formatter: page_width: 120` in `analysis_options.yaml`). Names follow Effective Dart.
* **Generated code:** never edit generated files (`*.g.dart`, `*.freezed.dart`, generated
  localizations, plugin registrants, anything under `build/`). Change the source and
  generate again.
* **Translations:** no user-facing text in code. Add or change it only in
  `lib/l10n/app_en.arb`, with a description for translators and proper plurals. English
  comes first. The project owner permits agents to translate the app, but in a later phase with low
  priority: do not start on the other `app_xx.arb` files until asked.
* **Versions:** the version in `pubspec.yaml` is `major.minor.patch+build`, for example
  `0.1.3+7`. The part before `+` always has three numbers. Never add a fourth one. Change it on
  every turn when the code was touched or edited. Do not change it on turns of
  conversation or when no code was touched: txt, md, pictures and other side files. Do not
  change the number after `+`. The release pipeline handles that.

### Warning Hygiene Rules (zero-warnings policy)

This is a new code base, so a build without any warning is possible, and required:
`dart analyze --fatal-infos` must report nothing. `analysis_options.yaml` turns on
`strict-casts`, `strict-inference` and `strict-raw-types`. Do not weaken it to make a
message go away.

**Imports**
* Remove unused imports. Order: `dart:`, then `package:`, each group alphabetical. Use
  `package:` imports, not relative ones.

**Exceptions**
* No empty `catch` blocks and no bare `print(e)`. Catch specific types with `on`. Catch
  everything only at the outer edge of a task. Log error *and* stack trace through the
  class's logger, then `rethrow`, return an explicit failure, or show the reason to the user.
* Every `Future` is awaited, returned, or marked with `unawaited()` and handles its own errors.

**Boolean parameters**
* No positional `bool` parameters. Use a `required` named parameter, an `enum`, or two
  well-named methods.

**Null safety**
* No `!` to silence the compiler. Handle the `null`, or explain in a comment why it cannot
  occur. No `late` for something that may be read before it is set. No `dynamic` outside
  decoding, where the value is checked at once.

**Asserts**
* `assert` does not run in release builds. Validate inputs with explicit checks that throw
  an error with a message, for example
  `throw ArgumentError.value(id, 'id', 'must not be empty')`.

**Warning suppressions**
* Every `// ignore:` must have a comment on the line above explaining why the suppression
  is intentional, and must cover one line. No `// ignore_for_file:` in handwritten files.

**Doc comments**
* Put generic types and code in backticks, as in `` `List<String>` ``, since bare angle
  brackets are read as HTML. Use `[Type.method]` only for symbols that are in scope.

**Adjacent strings**
* When splitting a string over several adjacent literals, make sure a space falls at the
  boundary. Do not split at a hyphen.

**Deprecated APIs**
* Do not call APIs that are deprecated in the project's Flutter version or in a resolved package.

**Unused code**
* Remove fields, locals, parameters and imports that are no longer used. Do not leave
  commented-out code behind.

**Dependencies**
* Keep each section of `pubspec.yaml` alphabetical, with exact versions (no `^`, no `any`).
  Commit `pubspec.lock`. Upgrade packages in a change of their own.

---

## 3. Strict Error Handling & Failure Protocols

* **No silent swallowing:** never write an empty `catch`. Errors must be logged with context,
  turned into an explicit failure result, and shown to the user where the user triggered
  the action, with file and reason. A `null` or an empty list must not hide the original
  error.
* **Explicit failure over default data:** when parsing EXIF/XMP, CSV or album
  files, requests of other apps or preferences, **never fall back to implicit placeholder
  values** (an empty string, `DateTime.now()`, `0` coordinates, the date of the file) when
  validation fails. Return an explicit `null` or throw. Writing a made-up date, camera or
  GPS position into a user's photo is data corruption. Fail loudly and traceably instead.
* **Write only what the user changed** into a photo. Metadata the app does not
  know is preserved. A test compares all metadata before and after.
* **No sidecar files:** never create, read or move `.xmp` files. Metadata a photo's format cannot
  hold stays in the library (`EDT-12` to `EDT-14`).
* **Never damage a file:** write to a temporary file next to it, verify, then replace in one
  step. Never overwrite an existing file. Delete an original only after its copy is complete.
* **Delete means recycle bin:** every delete command of the user goes through the recycle bin
  (`requirements.md`, 19.2). Only its cleanup after 30 days and the commands inside the bin
  delete photos for good. If the bin fails, report it; never fall back to deleting.
* **Unit test per bug:** for every reported bug, first write at least one unit test that
  reproduces it and fails. Put it in `packages/photo_core/test` when the logic is free of
  Flutter, otherwise in `test/`. After the fix, confirm with that test that the bug is gone.
* **Test per known defect:** section 29 of `requirements.md` lists defects of the old app.
  When you build a function named there, write its test first. The requirement's ID is part
  of the test's name, such as `EDT-19 does not write the app name as camera`.

---

## 4. Operational Steps & Verification Loop

For every development ticket or bug fix, work through this checklist in order. Do not skip
steps.

**Toolchain:** the Flutter version named in `pubspec.yaml`, stable channel. `flutter doctor`
must be clean for the platform you build. For Android: JDK 17 or 21 (the one bundled with
Android Studio works). `android/local.properties`, keystores and signing profiles are
git-ignored: never commit them. iOS can be built only on macOS. On Windows or Linux, leave
it to the macOS job of the CI, and say in your summary that you did not build it yourself.

### Step 1: Establish Environment Baseline

Before changing a single line of production code:

A. Pull the latest changes of the current branch from the remote. In team work, peer
   changes must be taken into account.

B. Verify the code base is in a working state, so that later failures can be traced to
   your changes:
  1. `flutter pub get` and `flutter build apk --debug` to resolve dependencies and confirm
     it compiles.
  2. `dart analyze --fatal-infos`, `dart test` in `packages/photo_core` and `flutter test`
     to confirm the existing checks pass.
  3. Write down any failure that already exists, so you don't mistake it for your own.

If the project has not been created yet, there is no baseline. Then the first task is the
skeleton of section 1, with these checks running and passing, before any feature.

### Step 2: Implement Changes

1. Name the requirement IDs you implement. Make your changes in the correct package and
   layer (section 1). Prefer putting new logic in `photo_core`, where it is easy to test.
2. When you change the local database schema, raise its schema version, add an upgrade
   step, and test the upgrade from each released version. Never change a released schema in
   place. The same goes for the versioned file formats.
3. When you change production code:
   * Add unit tests for new functions and classes, and widget tests for new screens.
   * When you remove obsolete, unused or merged code, remove its tests too.
   * When you change behaviour, update the related tests, and tell the project owner if
     `requirements.md` no longer matches.
4. **Don't repeat yourself:** before implementing anything, look for existing code that
   already does it: `photo_core`, `lib/shared`, the adapters in `lib/platform`, then the Dart and
   Flutter libraries and packages already in the project. When something similar exists,
   call it. When it needs a small change and has only one or two callers, extend it and
   update those callers. When the change is significant or there are many callers, add a
   broader function and reimplement the narrower one on top of it. Add a new function only
   when nothing similar exists.
5. Every platform difference needs an answer for both Android and iOS: implemented, or
   hidden from the user where `requirements.md` says so. No button that does nothing.

### Step 3: Self-Correction & Automated Cleaning

Before you present changes for human review, clean out temporary debugging code:

* Check your diff: no `print`, `debugPrint` or `dart:developer` `log` calls added for
  debugging may remain. Keep only logging that goes through the class's logger. Never log
  photo contents, positions or search texts.
* Remove unused imports, temporary comments and commented-out code.
* Run `dart format .`

### Step 4: Verification Testing Pipeline

Make sure your changes didn't break anything elsewhere:

1. Run the tests of the part you changed, narrowed down to the relevant file or name:

   `dart test test/file_naming_test.dart` in `packages/photo_core`
   `flutter test test/features/gallery --name "GAL-3"`

2. Then run the full suite as CI does: `dart format --output=none --set-exit-if-changed .`,
   `dart analyze --fatal-infos`, `dart test` in `packages/photo_core`, `flutter test`.
3. Build: `flutter build apk --debug`. For changes to manifest, permissions, native code,
   assets or dependencies, also `flutter build apk --release`, and on macOS
   `flutter build ios --release --no-codesign`.
4. For changes to the UI, permissions, storage or background work, run the app on a device
   or emulator and exercise the changed screen: Android 10 (API 29) and the newest Android,
   and an iOS simulator where available. Judge smoothness only in a profile build
   (`flutter run --profile`) on a real device.
5. Say in your summary what you ran, what passed, and what you could not check.

When something fails, read the compiler or test output, fix the cause and run the
verification again, until it finishes cleanly.
