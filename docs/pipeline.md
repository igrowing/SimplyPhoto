# Build pipeline

The workflow is [.github/workflows/ci.yml](../.github/workflows/ci.yml).

| When | What | Waits for |
| --- | --- | --- |
| Every push or merge, on every branch | Unit tests, format, analysis | |
| At the same time | Known vulnerabilities, passwords in the history, outdated packages. Only informs, blocks nothing | |
| Tests passed | Test build (`apk --split-per-abi --debug`) to GitHub Packages, as `com.simplytools:simplyphoto-debug` | Tests |
| Tests passed on `main` | Release build (`apk --split-per-abi --release`) to GitHub Releases, tag such as `v0.0.7-12` | Tests |

Pull requests from forks are tested and built, but nothing is published for them.

The pipeline replaces the number after `+` in the version by the number of its run, so each build can be installed over
the one before.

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
