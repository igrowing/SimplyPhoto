# Build pipeline

The workflow is [.github/workflows/ci.yml](../.github/workflows/ci.yml).

| When | What | Waits for |
| --- | --- | --- |
| Every push or merge, on every branch | Unit tests, format, analysis, [code coverage](#code-coverage) | |
| At the same time | Known vulnerabilities, passwords in the history, outdated packages. Only informs, blocks nothing | |
| Tests passed | Test build for `arm64-v8a` only (`apk --debug`) to GitHub Packages, as `com.simplytools:simplyphoto-debug` | Tests |
| Tests passed on `main` | Release build (`apk --split-per-abi --release`) to GitHub Releases, tag such as `v0.1.12-2` | Tests |

Pull requests from forks are tested and built, but nothing is published for them.

## Code coverage

The job *Unit tests* shows the covered lines of `photo_core` and of the app on the page of the run, with a list by file.
The `lcov.info` files are its artifact `coverage`. Only files that a test loads are counted, and generated texts are left
out. A low number fails nothing. Nothing is sent to another service.

## Version

`tool/bump_version.dart` raises the version in `pubspec.yaml`, for the pipeline and for `ship_apk.bat`:

| Build | `0.1.11+1` becomes | Kept |
| --- | --- | --- |
| `ship_apk.bat` | `0.1.12+1` | In the local `pubspec.yaml`, if the build succeeds |
| Test build | `0.1.12+1` | No |
| Release build | `0.1.12+2` | In a commit "Release 0.1.12+2" on `main`, which starts no new run |

Android looks only at the number after `+` and refuses a lower one than is installed. An equal one is fine. So **pull after
each release**: then local builds and releases can be installed over each other.

If `main` gets a newer push while a release is built, that release is left out, and the newer run makes one. If a rule
protects `main` against direct pushes, it must let GitHub Actions through, or the release job fails.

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
