# Hiding a folder from all apps

"Hide from all apps" (`COL-23`) puts an empty file `.nomedia` into the folder. Android then leaves the folder and its
subfolders out of its media index. In some folders newer Android versions ignore the file and even delete it. These
trials show where. They were made in December 2026 on emulators: a photo and the file were put into each folder, then
the system read the storage again.

| Folder | Android 16 (API 36) | Android 9 (API 28) |
| --- | --- | --- |
| Root of the storage | Ignored, file deleted | Hidden |
| `Pictures`, `DCIM` | Ignored, file deleted | Hidden |
| `Download`, `Movies`, `Documents`, `Music`, `Recordings` | Ignored, file deleted | Not tried |
| `DCIM/Camera` | Ignored, file deleted | Hidden |
| `DCIM/Screenshots`, `Pictures/Screenshots` | Ignored, file deleted | Hidden |
| `Screenshots` in the root | Ignored, file deleted | Not tried |
| Subfolders of `DCIM/Camera` and `DCIM/Screenshots` | Hidden | Not tried |
| Any other folder in `Pictures`, `DCIM`, `Movies`, `Download`, `Documents` | Hidden | Hidden (tried in `Pictures`) |
| A folder of the user in the root, also with a subfolder `DCIM` or `Camera` | Hidden | Not tried |
| `Android/media` and folders in it | Hidden | Not tried |

What the app does with this:

* It does not offer the command where Android 16 ignores the file, on any Android version (`canHideFromAllApps`).
* After it created the file and Android read the folder, it checks that the file is still there. If not, for example
  because a phone maker protects more folders, the user gets a message and nothing is noted as hidden.
* Android reads only the folder concerned again, not the whole storage. Removing the file brings the photos back.
