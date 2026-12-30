# SimplyPhoto architecture

How the app is built and how it works inside. It is meant for developers who are new to the code. The rules for writing
code are in [agents.md](agents.md), the reasons for each package in [docs/dependencies.md](docs/dependencies.md).

**Contents**

1. [Overview](#1-overview)
2. [Packages and layers](#2-packages-and-layers)
3. [Start of the app](#3-start-of-the-app)
4. [The library](#4-the-library)
5. [Keeping the library up to date](#5-keeping-the-library-up-to-date)
6. [Showing photos](#6-showing-photos)
7. [Search, filters and albums](#7-search-filters-and-albums)
8. [Changing photos](#8-changing-photos)
9. [Recognizing what is in a photo](#9-recognizing-what-is-in-a-photo)
10. [Places and the map](#10-places-and-the-map)
11. [Videos](#11-videos)
12. [Other apps and pinned mode](#12-other-apps-and-pinned-mode)
13. [Work in the background](#13-work-in-the-background)
14. [Threads and isolates](#14-threads-and-isolates)
15. [Privacy and errors](#15-privacy-and-errors)
16. [Tests, build and release](#16-tests-build-and-release)
17. [Where to put new code](#17-where-to-put-new-code)

## 1. Overview

SimplyPhoto is a gallery written in Flutter. It shows the photos and videos that are already on the phone, in their own
folders. There is no server and no account.

Four ideas shape the code:

* **The files belong to the user.** The app adds no files beside the photos to hold data about them. Titles, dates,
  places, ratings and tags are written into the photo if its format allows, otherwise they stay in the app's database.
* **The database is a copy that can be rebuilt.** Android's media index and the files are the source. Only what no file
  can hold exists in the database alone.
* **One way to the photos.** Every read and every change goes through the interface `PhotoRepository`.
* **Decisions in Dart, access in Kotlin.** The Kotlin code reads, writes and reports. Rules are plain Dart functions
  that a test can call without a phone.

```mermaid
flowchart TB
    user([User])

    subgraph app[SimplyPhoto]
        ui[Screens in Flutter]
        repo[PhotoRepository]
        db[(SQLite library)]
        native[Android adapters in Kotlin and C]
    end

    subgraph phone[Android phone]
        files[(Photo files)]
        index[(System media index)]
        geocoder[Address service]
    end

    tiles[OpenFreeMap<br/>map images]
    others[Other apps]

    user --> ui
    ui --> repo
    repo --> db
    repo --> native
    native --> files
    native --> index
    native -->|photo with open details| geocoder
    ui -->|only while a map is open| tiles
    native <-->|intents| others
```

| Platform | State |
| --- | --- |
| Android 10 (API 29) and newer | Built and released |
| iOS | Planned. The layers are prepared for it, but there is no `ios` folder yet |

## 2. Packages and layers

The project is a Dart workspace of two packages: the app itself, and `photo_core`, which knows neither Flutter nor
Android.

```mermaid
flowchart TB
    app["<b>lib/app</b><br/>puts everything together:<br/>services, main screen, commands"]
    features["<b>lib/features</b><br/>one folder for each feature:<br/>screens and controllers"]
    shared["<b>lib/shared</b><br/>what several features use"]
    data["<b>lib/data</b><br/>database and repository"]
    platform["<b>lib/platform</b><br/>adapters to the system"]
    core["<b>packages/photo_core</b><br/>domain and rules in pure Dart"]
    kotlin["<b>android/app/src/main</b><br/>Kotlin and C"]

    app --> features
    app --> shared
    app --> data
    app --> platform
    features --> shared
    features --> platform
    shared --> platform
    data --> platform
    platform --> core
    features --> core
    shared --> core
    data --> core
    platform -.->|platform channels| kotlin
```

An arrow means "imports". `lib/app` also uses `photo_core`, which is left out of the picture.

| Folder | Content |
| --- | --- |
| [packages/photo_core](packages/photo_core/lib/src) | Photos, albums, filters, sort orders, file names, EXIF and XMP, tags, recognized words, faces and their groups, place list, map pins, requests of other apps, and the interface `PhotoRepository` |
| [lib/data](lib/data) | `LibraryRepository` (implements `PhotoRepository`), `LibraryUpdater`, `PeopleStore`, the database schema, transfers of files, the place service |
| [lib/platform](lib/platform) | One adapter for each concern: media index, files, permissions, sharing, map, video, recognition, background work, ... Mostly an interface with an Android class |
| [lib/shared](lib/shared) | Settings, task queue, auto-tagger, previews, pictures of faces, toolbar, and the interfaces `PhotoCommands` and `PhotoViews` |
| [lib/features](lib/features) | `about`, `albums`, `editor`, `filter`, `folders`, `gallery`, `map`, `search`, `settings`, `tags`, `viewer` |
| [lib/app](lib/app) | Creation of the services, theme, main screen, and the implementations of `PhotoCommands` and `PhotoViews` |

Two rules keep the layers apart:

* **A feature never imports another feature.** If the gallery wants to open the tag picker, it calls `PhotoCommands`. If
  the filter wants to open a map, it calls `PhotoViews`. Both are interfaces in `lib/shared`, and `lib/app` implements
  them with the real screens.
* **A photo is a `PhotoId`, never a path.** The id is a number of the library. Only `lib/data` and `lib/platform` work
  with paths. An address for the player or for sharing is a `PhotoAddress`, which other code only passes on.

State lives in controllers (`ChangeNotifier` or `ValueNotifier`) that know no `BuildContext`. There is no package for
state management and none for dependency injection.

## 3. Start of the app

[lib/main.dart](lib/main.dart) has three entry points, as Android starts the app in three ways:

```mermaid
flowchart LR
    icon[App icon, or a photo<br/>opened by another app] --> main_activity[MainActivity]
    pick[Another app asks<br/>for a photo or a position] --> pick_activity[PickActivity]
    job[System, every 6 hours<br/>or while charging] --> check_job[CheckJob<br/>app is closed]

    main_activity --> main_entry["main()"]
    pick_activity --> pick_entry["pickMain()"]
    check_job --> background_entry["backgroundMain()"]

    main_entry --> app_services[AppServices.open]
    pick_entry --> app_services
    app_services --> library[LibraryServices.open]
    background_entry --> library

    app_services --> home[Home or PickHome]
```

The long-lived services are created once, in two steps, and handed down through constructors:

* `LibraryServices` ([library_services.dart](lib/app/library_services.dart)) needs no screen: crash reports, database,
  settings, place list, updater, repository and auto-tagger. This is all the background work uses.
* `AppServices` ([services.dart](lib/app/services.dart)) adds what a screen needs: task queue, stars, tag list, search
  words, map, position, pinned mode, requests of other apps.

```mermaid
sequenceDiagram
    participant M as main()
    participant S as AppServices
    participant L as LibraryServices
    participant H as Home

    M->>S: open
    S->>L: open
    L->>L: watch for crashes
    L->>L: open and migrate the database
    L->>L: finish an interrupted copy or move
    L-->>S: repository, updater, tagger, ...
    S-->>M: services
    M->>H: show the main screen
    H->>H: load the camera photos from the database
    Note over H: After the first frame
    H->>L: bring the library up to date
    H->>L: clean the recycle bin
    H->>L: let the auto-tagger work
    H->>H: handle the request of another app,<br/>or ask for permissions at the first start
```

The gallery appears from the database at once. It does not wait for the media index.

## 4. The library

The library is a SQLite database, `library.db`, in a private folder that Android leaves out of its backups. It is opened
by [library_database.dart](lib/data/library_database.dart) through `sqlite_async`, which runs the queries on other
isolates.

```mermaid
erDiagram
    photo ||--o{ photo_tag : "has"
    address |o--o{ photo : "is near"
    photo ||--o{ face : "shows"
    person |o--o{ face : "has"
    face ||--o{ not_person : "is not"
    person ||--o{ not_person : "is not"
    person ||--o{ different_person : "is somebody else"

    photo {
        INTEGER id PK "the PhotoId"
        INTEGER media_id "id in the media index, 0 if unknown"
        TEXT volume "storage volume, unique with path"
        TEXT path "below the root of the volume"
        TEXT folder
        INTEGER kind "image or video"
        INTEGER modified "seconds, 0 if unknown"
        INTEGER taken "wall clock time in ms"
        REAL latitude
        REAL longitude
        INTEGER rating
        TEXT title
        TEXT description
        INTEGER marks "1 favourite, 2 other tags, 3 both"
        INTEGER metadata_read "1 once the file was read"
        INTEGER seen "last run that saw the file"
        INTEGER missing_since "file is not there now"
        TEXT origin "path before it was deleted"
        INTEGER expires "end of its time in the bin"
        INTEGER town "number in the place list"
        INTEGER address "row in address"
        TEXT labels "recognized words"
        INTEGER label_state "failed attempts, 9 is done"
        INTEGER face_state "the same for faces"
        INTEGER stopped_at "where a video goes on, in ms"
        INTEGER motion "1 if a clip is inside the photo"
    }
    face {
        INTEGER id PK
        INTEGER photo_id
        REAL x1 "x1, y1, x2, y2: place in the photo"
        REAL quality "sure, large, from the front"
        BLOB vector "128 numbers to compare"
        INTEGER version "of the models"
        INTEGER person "empty if nobody is known"
        INTEGER part "group before the user merged"
        INTEGER placed "1 once it was compared"
        INTEGER scattered "1 if wrongly grouped"
    }
    person {
        INTEGER id PK
        TEXT name "empty without a name"
        INTEGER clear "1 if surely one person"
        INTEGER hidden "1 if the album is hidden"
        INTEGER main_face "face the user chose"
    }
    not_person {
        INTEGER face_id
        INTEGER person
    }
    different_person {
        INTEGER one
        INTEGER other
    }
    photo_tag {
        INTEGER photo_id
        TEXT tag
    }
    address {
        INTEGER id PK
        REAL latitude
        REAL longitude
        TEXT text
    }
    setting {
        TEXT key PK
        TEXT value
    }
```

The picture leaves out some columns, such as size, width and duration. The relations are kept by the code. The database
declares no foreign keys.

* **Schema versions:** the schema has version 13. A released version is never changed. A new one is added to the list of
  migrations.
* **Damaged database:** the file is renamed to `library.db.damaged`, an empty database takes its place, and the updater
  fills it again. The user is told.
* **Missing photos are kept:** if a file is gone, its row gets `missing_since` instead of being deleted. A photo that
  returns with a memory card or a permission still has its tags.
* **Dates taken** are the time on the clock of the camera, stored as if it were UTC. A photo taken at 18:00 shows 18:00
  in every time zone.
* **Settings** are rows of the table `setting`, behind the interface `SettingsStore`.

## 5. Keeping the library up to date

[LibraryUpdater](lib/data/library_updater.dart) follows Android's media index. It runs at the start, whenever the app
returns to the screen, when the index reports a change, after every command of the user, and in the background.

```mermaid
flowchart TB
    start([update]) --> elsewhere{Does the running<br/>app do it?}
    elsewhere -->|yes, for PickActivity| finish([done])
    elsewhere -->|no| access{Access to photos?}
    access -->|none: conclude nothing| finish
    access -->|partial or full| version{Has the index<br/>changed?}
    version -->|no| metadata
    version -->|yes, or unknown| index[Read the index in pages,<br/>200 rows first, then 1000 each]
    index --> disk[Leave out files that are<br/>not on the disk any more]
    disk --> upsert[Insert or update the rows,<br/>follow photos into and out of the bin]
    upsert --> missing[Mark rows that were not seen<br/>as missing]
    missing --> metadata[Read EXIF and XMP of new files,<br/>200 at a time, newest first]
    metadata --> towns[Find the nearest town<br/>of photos with a position]
    towns --> finish
```

* **Cheap when nothing changed:** from Android 11 on the index has a version. If that is the same as last time, the
  index is not read.
* **Bursts:** changes are collected for half a second. While the library fills, the screens are told at most every 5
  seconds.
* **One at a time:** only one update runs. A call in between leads to one more update afterwards.
* **The user goes first:** commands run inside `exclusive`. A running update stops at the next safe point, the command
  does its work, and a new update follows. So an update never sees half a copy.

## 6. Showing photos

A gallery does not know where its photos come from. It has a `PhotoSource`, a sealed class with four cases: the camera
photos, an album, a filter, or a list of chosen photos.

```mermaid
sequenceDiagram
    participant G as GalleryView
    participant C as GalleryController
    participant R as LibraryRepository
    participant D as Database isolate
    participant K as MediaChannel (Kotlin)

    C->>R: photos(source, order)
    R->>D: SELECT id, kind, modified, duration
    D-->>R: four packed columns
    R-->>C: PhotoList
    C-->>G: notifyListeners
    loop each cell in view
        G->>R: preview(id, size)
        R->>R: PreviewQueue decides the order
        R->>K: preview
        K-->>R: encoded image
        R-->>G: image
    end
    Note over R,C: After each change of the library
    R-)C: changes
    C->>R: photos(source, order)
```

**The list.** A `PhotoList` holds the whole gallery in four typed arrays, not in an object for each photo. That keeps
tens of thousands of photos small, and the grid knows its full length for the fast scroller. Which folder, title or tag
a photo has is only read when somebody asks.

**The previews.** Each cell first loads a soft preview of 160 pixels and then one that fits the cell. `PreviewQueue` in
`photo_core` makes four at a time: small ones first, then the ones asked for last. Requests for cells that have left the
screen are dropped. This matters while the user scrolls fast past hundreds of photos. Android's thumbnails are used
where they exist, otherwise the file is decoded at the size needed. Flutter's image cache keeps the results, with the
time of the file's last change as part of the key.

**The viewer.** It shows the previews first, then the photo at the size of the screen. When the user zooms in, only the
visible part is decoded in full resolution. So a huge photo never has to be in memory as a whole.

### Screens

```mermaid
flowchart TB
    home[Home] --> main_screen[MainScreen<br/>tabs that can be swiped]
    main_screen --> camera[Camera]
    main_screen --> albums[Albums]
    main_screen --> map[Map]
    camera --> gallery[Gallery]
    albums --> gallery
    map -->|photos of a pin| gallery
    results[Search or filter result] --> gallery
    gallery --> viewer[Viewer<br/>photos, videos, slideshow, details]
```

`TabResults` puts the results of a search or a filter as layers over a tab. Back closes the top-most thing first: a
selection, then a result, then the album.

## 7. Search, filters and albums

`PhotoFilter` is the only form in which a condition travels: between screens, into the settings, and into files. It is
an immutable value that can be written as JSON.

```mermaid
flowchart LR
    typed[Search text] --> filter[PhotoFilter]
    screen[Filter screen] --> filter
    file[Saved album<br/>.spalbum file] <--> filter
    filter --> condition[filterCondition<br/>tags, nothing detected,<br/>dates, area, rating, kind]
    filter --> words[idsWithText<br/>words and places]
    condition --> sql[SQL on the library]
    words --> sql
    sql --> gallery[Gallery]
    sql --> map[Map]
    sql --> count[Number of photos]
```

* **Every word must match somewhere:** tags, titles, folders, places, recognized words and names of people
  all count. Place names and
  recognized words are found in the user's language and in English.
* **A saved album is a file** with the ending `.spalbum` in a folder of the user. It holds a filter and an order, not a
  list of photos. New photos that fit appear by themselves, and the album survives a new installation.
  The file has a version. A new condition raises it, but only in files that use that condition, so that older versions
  of the app can still open all others.
* **"Nothing detected"** finds photos that were looked at without a result
  ([section 9](#9-recognizing-what-is-in-a-photo)), also those that could not be read in 3 attempts. Videos and photos
  that still wait for their first turn are left out.
* **Other albums:** folders, fixed albums (favourites, tagged, all photos, all videos, everything, recycle bin) and one
  for each known messenger, and one for each [person](#people). All are values of the sealed type `AlbumId`.
* **Hidden albums:** an album can be hidden in this app only, which is a setting. A folder can also be hidden from all
  apps with a `.nomedia` file. Where Android respects that file is in [docs/hiding.md](docs/hiding.md). Hiding a
  person hides only the album: the photos stay visible elsewhere.

## 8. Changing photos

Commands that change photos take the same way, whether they start in a gallery or in the viewer. Only renaming a single
photo is simpler, as it needs neither a task nor a report:

```mermaid
sequenceDiagram
    actor U as User
    participant P as PinnedCommands
    participant A as AppPhotoCommands
    participant T as PhotoTasks and TaskQueue
    participant R as LibraryRepository
    participant F as Files

    U->>P: delete, move, edit, ...
    Note over P: Does nothing while the app is pinned
    P->>A: pass on
    A->>A: ask for a folder, a tag, a date,<br/>or whether to delete
    A->>T: begin
    T->>T: may files be changed? can these be written?
    T->>R: do the work, one photo after another
    loop each photo
        R->>F: change the file
        R->>R: change its row
        R-->>T: progress
    end
    R-->>T: ChangeReport: done and failed
    T-->>U: message, with Undo or the list of failures
```

`TaskQueue` runs long tasks one after another. After a second a bar and a notification show how far the task is, with a
button to cancel it. The notification belongs to a foreground service (`TaskService`), which keeps the app and the phone
awake.

### Writing metadata

Metadata goes into JPEG, PNG and WebP files. For other formats it stays in the database, and the user is told before
such a photo is shared. The app never replaces a file before the new one is proven good:

```mermaid
flowchart TB
    read[Read the EXIF and XMP blocks] --> change[Change only the fields<br/>the user changed]
    change --> needed{Is there anything<br/>to write?}
    needed -->|no| unchanged([File stays as it is])
    needed -->|yes| copy[Write a hidden copy beside the file.<br/>The picture is copied byte by byte]
    copy --> verify{Can the copy be read back<br/>with the new values?}
    verify -->|no| discard([Delete the copy, report the failure])
    verify -->|yes| same{Is the original<br/>still unchanged?}
    same -->|no| discard
    same -->|yes| rename([Rename the copy over the original])
```

`rewriteMetadata` in `photo_core` decides *what* the new file consists of, as a list of old and new parts.
[metadata_files.dart](lib/platform/metadata_files.dart) writes it.

### Copy and move

* **On the same volume** a move is a rename. A whole album is moved as one folder, and its photos keep their ids and
  with them everything known about them.
* **To another volume** the file is copied, compared byte by byte with the original, and only then is the original
  deleted.
* **A taken name** gets a number. Nothing is ever overwritten.
* **If the app is killed** in between: before each file, [PhotoTransfers](lib/data/photo_transfers.dart) notes in the
  database what is about to happen. The next start finds the note and completes or undoes that one transfer.

### Recycle bin

Deleting moves a photo into a recycle bin for 30 days.

Every command that deletes something asks first, with `askWhether` in `lib/shared`: photos, albums, earlier entries of a
text field, known addresses and problem reports. Tags have a dialog of their own with more choices. For an album the
question is asked before `PhotoCommands.delete`, which then does not ask again about its photos.

| Android | Bin | Cleaned by |
| --- | --- | --- |
| 11 and newer | The system's own (`SystemRecycleBin`) | The system |
| 10 | A hidden folder `.SimplyPhoto/bin` on each volume (`OwnRecycleBin`) | The app, at most once a day |

```mermaid
stateDiagram-v2
    [*] --> Shown
    Shown --> InBin : delete
    InBin --> Shown : undo or restore
    InBin --> [*] : delete for good, or 30 days are over
    Shown --> Missing : file is gone
    Missing --> Shown : file is back
```

The name of the file in the bin tells where it came from and when it expires. So the library can be rebuilt without
losing track of deleted photos. If the bin fails, the photo stays where it is. The app never falls back to deleting it
for good.

## 9. Recognizing what is in a photo

A small image model, TinyCLIP, runs on the phone. It turns a photo into a vector. The vectors of the words were computed
beforehand and are shipped with the app, so recognizing means comparing.

```mermaid
flowchart LR
    subgraph build[Made once by a developer]
        list[labels.txt<br/>word list] --> script[make_labels.py]
        script --> bin[labels.bin<br/>word vectors and limits]
        script --> model[labels.tflite<br/>image model]
    end
    subgraph run[On the phone]
        photo[Photo<br/>224 x 224 pixels] --> litert[LiteRT<br/>in Kotlin]
        litert --> vector[Vector]
        vector --> vocabulary[LabelVocabulary<br/>in photo_core]
        vocabulary --> labels[At most 5 words<br/>in the library]
    end
    model --> litert
    bin --> vocabulary
```

**The words:** [labels.txt](assets-source/labels.txt) holds 328 words, one per line: its key, what the model is asked
for, the same thing in the Open Images collection, and its general words. A dog is also an animal and a pet.
[make_labels.py](assets-source/make_labels.py) tests each word on labelled photos of that collection and sets the limit
from which on it counts. Where those photos mislead, the limit is set by hand in the list. Broad words, such as
"building" or "landscape", are for photos that no exact word fits. They are left out beside a more exact one.

**A new word list** has a new version. When the app finds one, it recognizes all photos again by itself. The words found
before stay until a photo has had its turn.

[AutoTagger](lib/shared/auto_tagger.dart) looks at one photo after another, newest first, and saves each result at once.
An interruption loses nothing.

It steps back in these cases:

| It waits | When |
| --- | --- |
| For the moment | A task of the user runs, or the library is being read |
| Until the phone has cooled down | The phone is hot (thermal status severe or worse) |
| For the charger | The user wants that or cancelled the work, or more than 50 photos wait and the battery is below 20% |

It also looks for [faces](#people), in the same pass and with one progress. Words and faces are switched on and off
separately, and each photo remembers separately what is still missing.

Each of the two gives up after 5 failures in a row, while the other goes on. It tries again when the user switches it
off and on, or when a new version brings other words or models. As a
crash inside the model would end the whole app, the failure is counted *before* the attempt and taken back afterwards.

The recognized words are keys, not texts. They are translated when shown, and never written into the photo.

### People

The app finds faces and groups the photos of the same person. Each person gets an album in the part "People" of the
Albums tab. Two more models run on the phone: YuNet finds the faces, SFace turns each into a vector.
[make_faces.py](assets-source/make_faces.py) converts both. How the models and limits were chosen, with all numbers, is
in [docs/face-grouping.md](docs/face-grouping.md).

```mermaid
flowchart TB
    photo[Photo<br/>up to 2000 pixels] --> find[find_faces.tflite<br/>in Kotlin]
    find --> choose[chooseFaces<br/>drops doubtful, repeated<br/>and small ones]
    choose --> compare[compare_faces.tflite<br/>each face turned upright,<br/>112 x 112 pixels]
    compare --> save[PeopleStore.save<br/>place, quality, vector]
    save --> group[groupFaces<br/>after every 50 photos,<br/>and before waiting]
    decisions[(Names and corrections<br/>of the user)] --> group
    group --> persons[(face.person)]
    persons --> board[Albums tab:<br/>personsWithAlbum]
    persons --> search[Search and filter<br/>by name]
```

| Part | Task |
| --- | --- |
| [face_geometry.dart](packages/photo_core/lib/src/faces/face_geometry.dart) | Which finds are faces, how good each is, how to cut it out |
| [face_groups.dart](packages/photo_core/lib/src/faces/face_groups.dart) | All rules and limits for grouping, as functions without a database |
| [people.dart](packages/photo_core/lib/src/faces/people.dart) | The interface `PeopleLibrary`, reached through `PhotoRepository.people`, and who gets an album |
| [people_store.dart](lib/data/people_store.dart) | `PeopleStore`, which implements it on the database |

**Reading once.** Decoding a photo takes longer than the models. So faces come first, as they need the larger picture,
and the words are then recognized from the same one.

**Grouping.** `groupFaces` joins the two most similar groups, again and again, while their faces are alike enough on
average. Only new faces start this, as the others were compared before. `PeopleStore` runs its commands one after
another: it reads all faces, decides on the isolate of the database without blocking writes, and then stores the result.

* **Two faces in one photo** are two people, unless they are very much alike, as in a mirror. A few such photos do not
  keep two groups apart, as a single wrong face would be enough for that.
* **Poor faces** (small, blurred, turned away) look alike. They never start a group, but may join a person they clearly
  resemble.
* **Persons without a name** get an album only from 5 photos on, and only if the faces are clearly those of one person
  or the user merged them. All others stay in the database without being shown.

**What the user decides** always wins, also when faces are grouped or scanned again:

| Command | What is stored |
| --- | --- |
| Rename | `person.name`. If somebody is called so already, the app asks whether it is the same person |
| Merge, or Yes to "Is this the same person?" | The faces move to one person. The merged groups stay apart in `face.part`, so that a new face only has to resemble one of them, such as a child at one age |
| No to that question | A row in `different_person` |
| Not this person | A row in `not_person` for each face |
| Wrongly grouped | The person goes, and `face.scattered` keeps these faces from forming a group again |
| Hide | `person.hidden` |
| Choose face, Use as main face | `person.main_face`. It counts only while that face belongs to the person and its photo is shown. Otherwise the app takes the best face |

A group that existed before never joins a person with a name by itself. Instead, the open album of a person asks about
the one that resembles it most (`PersonAlbum` in [person_question.dart](lib/shared/person_question.dart)).

**Scanning again.** `facesVersion` is raised when the models or their settings change. All photos are then scanned
again, and `matchFaces` finds the old faces in the new result, so that names and corrections stay. If only the rules for
groups change, a migration marks the faces to be compared again, without a new scan.

**Pictures of faces** are not stored. `FaceImage` cuts them out of the photo when they are shown.

Faces, vectors and names stay in the database. They are never written into a photo. While the user has switched the
function off, nothing is scanned or shown, but the data stays until the user deletes it in the settings.

## 10. Places and the map

**Towns** work offline. [tool/make_places.dart](tool/make_places.dart) makes `places.bin.gz` from GeoNames data.
`PlaceService` keeps the list on an isolate of its own and drops it after a minute without questions. The updater stores
the number of the nearest town with each photo. The name is looked up in the language of the user.

**Addresses** (street and number) come from the phone's address service. Only the photo whose details are open is looked
up, and only if the user did not switch that off. The answer also counts for photos taken within 30 metres.

**The map** is drawn by MapLibre with images from OpenFreeMap. The pins are Flutter widgets above it:

```mermaid
flowchart LR
    positions[Positions of all photos<br/>that fit the filter] --> merge[mergePins<br/>in photo_core]
    camera[Part of the world in view] --> merge
    merge --> layer[PinLayer<br/>pins that never overlap]
    map[MapSurface<br/>MapLibre and OpenFreeMap] --> screen[Photo map]
    layer --> screen
```

Only `lib/platform/map_surface.dart` knows MapLibre. The rest of the app works with `MapCamera` and `PhotoPin`.

## 11. Videos

```mermaid
flowchart LR
    open[openAnyVideo] --> test{What is it?<br/>The first bytes tell}
    test -->|MPEG-1| mpeg[pl_mpeg in C<br/>MpegPlayer in Kotlin]
    test -->|AVI| avi[MediaPlayer in Kotlin<br/>Media3 with our AviExtractor]
    test -->|anything else| system[video_player<br/>decoders of the phone]
    mpeg --> playback[VideoPlayback]
    avi --> playback
    system --> playback
    playback --> viewer[Viewer]
```

Android itself cannot play old MPEG-1 files. The app therefore contains a small decoder. Pictures go to the screen
through a Flutter texture, and the sound sets the pace. AVI files are decoded by the phone, but many hold MP3 sound cut
at the wrong places, at which its decoder stops. `AviExtractor` cuts it anew, and `AviVideo` makes the preview. An iPhone
cannot play AVI, so there such files are left out (`isLeftOut` in `photo_core`). The viewer only knows the interface `VideoPlayback` and does not
notice which player is at work.

**While a video plays,** fingers do something else than on a photo: holding doubles the speed, and a swipe up or down
changes the phone's volume (`VolumeController`). Speeds and what counts as the end of a video are rules in
[video_rules.dart](packages/photo_core/lib/src/video_rules.dart). All three players keep the pitch of voices. In
`MpegPlayer` the system stretches the sound, which stays the clock for the pictures.

**Going on where a video stopped:** `VideoController` stores the place in the library when the video is stopped, however
that happens. The updater forgets it when the file changes. A slideshow neither uses nor changes it.

**Motion photos:** a clip of a few seconds is inside the photo's own file. `findMotionClip` in
[motion_clip.dart](packages/photo_core/lib/src/metadata/motion_clip.dart) looks where the XMP of Google, the trailer of
Samsung or Huawei, or the `mpvd` box of a HEIC say it is, and believes them only if a whole MP4 lies there. The updater does this
while it reads the metadata, and the library stores only yes or no (`photo.motion`). The place is found anew each time
the clip is played, as editing the metadata moves it. `MediaPlayer` then reads that part of the file through `ClipSource`,
without a copy, and `MotionController` plays it again and again while a finger holds the photo.

**Pan and zoom in a slideshow:** [slide_motion.dart](packages/photo_core/lib/src/slide_motion.dart) says how each photo
moves. Poses are shares of the photo's own size, so the place where it rests stays covered on every screen. The
viewer moves the pose apart from the user's own zoom (`PhotoView`), which would load parts of the photo in full
resolution. `PhotoPage` keeps animations still, as only their decoder knows how many pictures the file has.

## 12. Other apps and pinned mode

`RequestsChannel` turns an Android intent into a plain map. `AppRequest` in `photo_core` checks it and decides what it
means.

```mermaid
flowchart TB
    intent[Intent] --> channel[RequestsChannel]
    channel --> request[AppRequest.read]
    request --> activity{Which screen?}
    activity -->|MainActivity| app_requests[AppRequests]
    activity -->|PickActivity| pick_home[PickHome]
    app_requests --> show[Show a photo, folder,<br/>saved album or position,<br/>or edit a photo]
    pick_home --> answer[Hand photos or a position<br/>back to the other app]
```

* A photo that is not in the library, such as an attachment, gets a negative `PhotoId` for as long as the app runs.
* `PickActivity` belongs to the task of the other app, so it can run beside `MainActivity` on the same database. If the
  app itself runs, the picker leaves updates of the library to it.
* Photos leave the app only as content addresses with a temporary permission to read, never as paths.

**Pinned mode** uses Android's screen pinning to lend the phone to somebody. Two classes protect the photos,
independently of the buttons on the screen: `PinnedCommands` refuses every command, and `PinnedGuard` closes every
screen that is not meant for a guest.

## 13. Work in the background

Android's job scheduler starts `CheckJob` every 6 hours if the battery is not low, and additionally while charging when
photos still wait to be recognized. It looks for new photos, cleans the app's own recycle bin and recognizes photos.

```mermaid
sequenceDiagram
    participant J as JobScheduler
    participant C as CheckJob
    participant A as Running app
    participant H as Engine without a screen

    J->>C: start
    alt the app runs
        C->>A: check
        A-->>C: are photos left?
    else the app is closed
        C->>H: start backgroundMain()
        H-->>C: ready
        C->>H: check
        H-->>C: are photos left?
        C->>H: close
    end
    opt photos are left
        C->>J: go on while charging
    end
```

When the user opens the app during such a check, the hidden engine is told to stop after its current photo.

## 14. Threads and isolates

The UI isolate only draws and decides. Heavy work happens elsewhere:

| Work | Where |
| --- | --- |
| Database queries, packing of long lists, text search, grouping of faces | Isolates of `sqlite_async` |
| Reading and writing metadata, copying and comparing files, histogram | `Isolate.run` |
| Place list | A long-lived isolate, ended after a minute without use |
| Media index | One Kotlin thread |
| Previews, whole photos | Kotlin pools of 4 and 2 threads, so neither waits for the other |
| Media scanner, system recycle bin | One Kotlin thread |
| Models for words and faces | One Kotlin thread with background priority |
| MPEG-1 video | One Kotlin thread for each open video |
| AVI video | The threads of Media3 |

Dart and Kotlin talk through these platform channels:

| Channel `simplyphoto/...` | Kotlin | Purpose |
| --- | --- | --- |
| `media`, `media_changes` | `MediaChannel` | Media index, previews, decoding, scanner, system recycle bin |
| `access` | `AccessChannel` | Permissions |
| `actions` | `ActionsChannel` | Share, edit elsewhere, wallpaper, screen saver, volume |
| `requests` | `RequestsChannel` | Requests of other apps, and the answers |
| `tasks`, `task_cancelled` | `TasksChannel` | Notification of long tasks |
| `background` | `BackgroundChannel` | Checks while the app is closed |
| `recognition` | `RecognitionChannel` | Models for words and faces |
| `device` | `DeviceChannel` | Battery and temperature |
| `places`, `location` | `PlacesChannel` | Address service, position, graphics test for the map |
| `video` | `VideoChannel` | MPEG-1 and AVI videos |
| `pinning`, `pinning.states` | `PinningChannel` | Pinned mode |
| `problems` | `ProblemsChannel` | Crashes and earlier ends of the app |

## 15. Privacy and errors

The app goes online for two things only: map images while a map is open, and the address of the photo whose details are
open. [test/privacy_test.dart](test/privacy_test.dart) searches the source for other addresses and for code that opens a
connection, and fails if it finds any. The promise to the users is in [PRIVACY.md](PRIVACY.md).

**Permissions:** all-files access lets the app change files outside its own folder on Android 11 and newer.
Android 13 and newer have a permission of their own for seeing photos, so there the app still shows them without
all-files access. If the user allows some photos only, it works with those.

**Errors** are never hidden:

* A command returns a `ChangeReport` with the failed files and the reason for each. The user can open the list.
* A value that cannot be read from a photo is `null`. The app never invents a date or a position.
* Uncaught errors become a report on the phone (`ProblemReports`). At the next start the user may share it. Nothing is
  sent by itself.
* Log messages contain no photo contents, positions or search texts.

## 16. Tests, build and release

| Tests | Where | What they need |
| --- | --- | --- |
| Rules, formats, metadata | `packages/photo_core/test` | Only Dart |
| Database, repository, files | `test/data` | A real SQLite database in a temporary folder |
| Screens and controllers | `test/features`, `test/app` | Widget tests with replaced adapters ([test/fakes.dart](test/fakes.dart)) |
| Adapters | `test/platform` | Simulated platform channels |

Names of tests and comments in the code contain codes such as `GAL-6`. They point to the list of requirements, which is
not part of the repository.

```mermaid
flowchart LR
    push[Push] --> test[test<br/>format, analysis,<br/>unit tests, coverage]
    push --> security[security<br/>vulnerabilities, secrets,<br/>only informs]
    test --> package[package<br/>debug APK to<br/>GitHub Packages]
    test -->|only on main| release[release<br/>signed APK to<br/>GitHub Releases]
```

To check a change on your computer:

```shell
flutter pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
flutter test
cd packages/photo_core && dart test
```

`flutter build apk --debug` builds a test version, which stands beside the released app on a phone. The version name
comes from [pubspec.yaml](pubspec.yaml), the build number from the run of the pipeline. Details, also about the signing
key, are in [docs/pipeline.md](docs/pipeline.md).

**Texts** are in [lib/l10n/app_en.arb](lib/l10n/app_en.arb), the translations beside it in `app_xx.arb`.
`flutter gen-l10n` makes Dart code from them. A new or changed text must be translated in all of them:
[translations_test.dart](test/shared/translations_test.dart) fails otherwise. Which language the app uses, for its
texts, recognized words and places alike, is decided in [app_language.dart](lib/shared/app_language.dart).

## 17. Where to put new code

| You want to ... | Start here |
| --- | --- |
| Add a rule or a calculation | `photo_core`, with a plain Dart test |
| Add a condition to the filter | `PhotoFilter` with its JSON, `conditionsOf` for the map, [filter_condition.dart](lib/data/filter_condition.dart), the filter screen with its controller, and `describeFilter` for the heading. Raise the version of the album file |
| Add a language | `app_xx.arb`, its own name in [app_language.dart](lib/shared/app_language.dart), `_languages` in [make_places.dart](tool/make_places.dart) with a new place list, `edit_properties` in `android/app/src/main/res/values-xx`, and the list in `translations_test.dart` |
| Add a word to recognize | A line in [labels.txt](assets-source/labels.txt), then `python assets-source/make_labels.py --words`, a text under `labelName` in every `app_xx.arb`, and the number of words in `label_names_test.dart` |
| Change how faces are grouped | The limits in [face_groups.dart](packages/photo_core/lib/src/faces/face_groups.dart) and their reasons in [docs/face-grouping.md](docs/face-grouping.md), then a migration that has the faces compared again. For other models or another way to cut out faces, raise `facesVersion` instead |
| Store something new about a photo | A new migration in [library_database.dart](lib/data/library_database.dart), then the repository |
| Add a command for photos | `PhotoCommands`, `AppPhotoCommands`, **and** `PinnedCommands` |
| Use a function of the system | An interface with an Android class in `lib/platform`, a thin Kotlin channel, and a fake for tests |
| Add a screen | A folder in `lib/features`. Connect it with others through `lib/app` |
| Support another format for metadata | `metadata_reader.dart` and `metadata_writer.dart` in `photo_core`, and `_writableTypes` in the repository |
| Add a package | Check its license, compare it in [docs/dependencies.md](docs/dependencies.md), add it to the credits of the About screen |
