# Build pipeline

The workflow is [.github/workflows/ci.yml](../.github/workflows/ci.yml).

| When | What | Waits for |
| --- | --- | --- |
| Every push or merge, on every branch | Unit tests, format, analysis, [code coverage](#code-coverage) | |
| At the same time | Known vulnerabilities, passwords in the history, outdated packages. Only informs, blocks nothing | |
| Tests passed | Test build for `arm64-v8a` only (`apk --debug`) to GitHub Packages, as `com.simplytools:simplyphoto-debug` | Tests |
| Tests passed on `main` | Release build for `arm64-v8a` only (`apk --release`) to GitHub Releases, tag such as `v0.1.12-27` | Tests |

Pull requests from forks are tested and built, but nothing is published for them.

## Code coverage

The job *Unit tests* shows the covered lines of `photo_core`, of the app and of both on the page of the run. Its artifact
`coverage` is an HTML report: unpack it and open `index.html`. It has the folders and files, and for each file its
classes, methods and source with the lines that ran. `tool/coverage_report.dart` makes it from the `lcov.info` files of
both test runs, and counts a line once. Generated texts are left out. A low number fails nothing. Nothing is sent to
another service.

## Version

The pipeline writes nothing to the repository. Both builds take the version name, such as `0.1.11`, from `pubspec.yaml`
as pushed, and the number after `+` from the number of the run (`--build-number`). So raise the version name yourself
before you push.

`ship_apk.bat` raises the last number of the name with `tool/bump_version.dart` and keeps the number after `+`.

Android refuses a lower number than is installed. A release built by the pipeline therefore has a higher one than a local
build, and `ship_apk.bat` cannot install over it unless you raise the number after `+` above that of the release.

## Packages

GitHub Packages has no type for single files. The APKs are therefore a Maven package; its page lists them under *Assets*.
Test builds have the application id with `.debug` and stand beside the released app. Each is signed with a new debug key,
so remove the installed test build before you install another one.

## Release key

The release job stops with an error until these secrets exist (repository *Settings > Secrets and variables > Actions*):

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | The keystore file as Base64 text |
| `ANDROID_KEYSTORE_PASSWORD` | `storePassword` of `android/key.properties` |
| `ANDROID_KEY_ALIAS` | `keyAlias` |
| `ANDROID_KEY_PASSWORD` | `keyPassword` |

This PowerShell command copies the keystore as Base64 text to the clipboard:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\path\to\release.jks")) | Set-Clipboard
```

Use the same key as `ship_apk.bat`. Android refuses an update that is signed with another one.
