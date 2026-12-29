# Grouping photos by faces

The part "People" of the Albums tab (`requirements.md`, 18.5) needs two models: one finds faces, the other turns each
face into a vector, so that faces of the same person can be found by comparing vectors. These trials chose the models
and settings. They were made in December 2026 on a PC with OpenCV 4.11, with random photos of one private collection.
What followed in the app itself is at the end.

## Models

| Purpose | Model | Size | License |
| --- | --- | --- | --- |
| Find faces | YuNet, `face_detection_yunet_2023mar.onnx` | 0.23 MB | MIT |
| Compare faces | SFace, `face_recognition_sface_2021dec_int8.onnx` | 9.9 MB | Apache 2.0 |

Both come from [OpenCV Zoo](https://github.com/opencv/opencv_zoo). Its publishers do not name the data SFace was
trained on. The project owner accepts that for a free app. The full SFace model (38.7 MB) grouped about as well as the
small one.

YuNet was compared with BlazeFace (full range) on 1200 photos. Counted are faces at least 2 % as wide as the longer side
of the photo is long. The faces were judged by eye on a sample of 264 finds, 30 of them faces in photos with 4 or more.
Faces that every method missed are not counted.

| | YuNet, 640 pixels | BlazeFace | BlazeFace, whole photo and 9 parts |
| --- | --- | --- | --- |
| Lowest score | 0.7 | 0.7 | 0.7 |
| Found, all photos | 93 % | 55 % | 85 % |
| False alarms in 1200 photos | about 9 | about 9 | about 34 |
| Time per photo on the PC | 73 ms | 27 ms | 135 ms |

In photos with 4 or more faces YuNet found 93 %, BlazeFace 39 % (lowest score 0.6) and 68 % with parts.

## Settings

| Step | Setting |
| --- | --- |
| Photo for YuNet | Longer side reduced to 640 pixels |
| Lowest score of a face | 0.8. Stricter than above, as fewer false faces matter more for grouping |
| Overlap limit (NMS) | 0.3 |
| Smallest face | 2 % of the longer side of the photo |
| Crop for SFace | 112 x 112 pixels, turned and scaled by YuNet's five points. Taken from the photo at half its size, not from a copy reduced to 1600 pixels |
| Comparison | Cosine similarity of the vectors, scaled to length 1 |
| Grouping | The two most similar groups are joined, again and again, while the average similarity of their faces is at least **0.30** |
| Same photo | Groups with faces of the same photo are not joined if these have a similarity below **0.6** and are more than **10 %** of the faces of the smaller group (`PEO-17`) |
| Poor faces | A face with a quality below **0.2** starts no group and does not count in the average of one. It joins the most similar person with at least 3 good faces from an average of **0.40** on (`PEO-21`). The same holds for faces the user called wrongly grouped (`PEO-22`) |
| New photos | A new face, or some new ones together, join a person by the same limit. A group that was there before joins a person with a name only after a question (`PEO-19`) |
| Merged persons | Groups the user merged stay parts of the person (`face.part`). A new face is compared with each part, not with the average of all, as they may not look alike (`PEO-20`) |
| Question "Is this the same person?" | The average of the 5 best similarities between both is at least **0.42**, and the average of all at least **0.24**, both albums with at least **5** photos (`PEO-19`) |
| Album without a name | From 5 photos on (`PEO-7`), and only if at least 3 faces have a similarity of **0.5** or more to another face in it, and the average of all is at least **0.42** (`PEO-18`), or if the user merged it |

## Results

2400 photos: 1200 to choose the settings (A) and 1200 others to check them (B). Faces of the two most frequent people
were labelled by eye; 36 uncertain faces were left out. The numbers are the faces of the most frequent person that are
in her main album.

| Limit | A | B | A and B together | Her albums, A and B together |
| --- | --- | --- | --- | --- |
| 0.36 | 124 of 134 | 95 of 116 | 203 of 250 | 4 |
| **0.30** | 126 of 134 | 105 of 116 | 230 of 250 | 1 |

Her main album had no wrong face in A and in B, and 1 in both together.

* **Do not go lower by itself.** Joining small groups to a large one by their few best matches caught up to 133 of 134
  faces, but brought 10 or more wrong ones. Such cases are for the question of `PEO-19`, if the group has an album.
* Mirroring the face and averaging both vectors brought no clear gain and takes twice the time.
* The rule of `PEO-18` removed all four groups of statues, a dog and blurred faces, and kept those of friends. It was
  chosen on the same photos.
* Ski goggles, hoods, and helmets with sunglasses still end up in groups of their own or in mixed ones.

## In the app

`assets-source/make_faces.py` rebuilds both models for LiteRT. On made-up pictures the scores of YuNet differ by at most
0.0003 from the original, and the vectors of SFace have a similarity of at least 0.994 to the original ones.

320 of the trial's photos were scanned on an emulator with Android 16: 108 of the 109 faces of the PC trial were found,
2 were new, and the vectors had a similarity of 0.96 (median, lowest 0.84) to those of the PC. The two frequent people
had one album each, together with one wrong face. The usual times per photo were:

| Part | Time |
| --- | --- |
| Read the photo, longer side up to 2000 pixels | 130 ms |
| Find faces | 42 ms |
| Compare the faces, only in photos with faces | 33 ms |
| Labels, from the photo already read | 28 ms, instead of about 105 ms when reading it again |

Grouping all 8,191 faces at once takes about 5 seconds on the PC, which happens only when the rules change. Adding to
known groups takes 2 to 3 ms with 757 faces, and less than a second with 10 000 (a test checks that).

Adding photos step by step, 20 with faces at a time, gives about the same as all at once: 228 of 250 faces of the most
frequent person when the newest come first, 231 when the oldest do, 222 in a random order.

If the two people get a name after the first 100 photos with faces, 204 to 232 of 250 and 146 to 149 of 152 faces are in
their albums at the end, with at most 2 wrong ones. At first new photos of a person joined only one by one, and those that
came together stayed apart: only 54 to 61 of 250 were in the album. For the largest album the app asks about 5 to 13 groups
in all, of which 1 or 2 are the same person. A lower limit than 0.42 brings more questions but hardly more faces.

## Checked with corrections of the owner

The owner merged 5 albums into 3 people and took 36 wrong faces out of albums. All 5 were similar enough to be joined
(0.31 to 0.37), but 1 or 2 photos showed both groups. The numbers are albums from 5 photos on for these three people, and
the photos in the main ones.

| Photos with both allowed | Albums | First person | Second person |
| --- | --- | --- | --- |
| None | 12 | 743 | 781 |
| 5 % | 11 | 769 | 781 |
| **10 %** | 7 | 785 | 797 |
| 20 % | 7 | 788 | 792 |
| 30 % | 6 | 793 | 792 |

20 of the 36 wrong faces were poor ones. Children and siblings are still to be checked.

With these rules the owner went through 167 albums without a name: 65 were wrongly grouped (mixes of strangers and friends,
drawings, things; many small pictures from messengers), 102 were kept or merged. The average similarity of their faces was the
best sign, better than quality, size, or all signs together. "Is this the same person?" was answered No 29 times.

| Least average similarity of an album | Rejected ones hidden | Kept ones hidden |
| --- | --- | --- |
| 0.40 | 9 of 65 | 4 of 102 |
| **0.42** | 24 of 65 | 5 of 102 |
| 0.44 | 32 of 65 | 15 of 102 |

| Least average similarity for the question | Wrong questions left | Merged groups that qualify |
| --- | --- | --- |
| None | 29 of 29 | 17 of 17 |
| 0.22 | 12 of 29 | 16 of 17 |
| **0.24** | 5 of 29 | 15 of 17 |
| 0.26 | 3 of 29 | 14 of 17 |

The limits were chosen with the same answers, so elsewhere they will do a little worse.

They did: the next 17 questions were answered No, and 2 groups were merged. Of all 46 pairs that were answered No, 28 had
a group with fewer than 5 faces, and only 12 were two albums. All merged groups of that size together brought 22 faces. So
the question is only about two albums with at least 5 photos each.

## On a real phone

Huawei P30 Pro, Android 10, 22,824 photos: 8,507 faces. The medians per photo were 104 ms to read it, 62 ms to find faces,
30 ms to compare them, and 56 ms for the labels, together about 0.2 to 0.25 seconds. With the screen on it scanned 200 to 300
photos a minute. The app used 350 to 670 MB of memory, and 500 MB at the end. No photo failed.

## With a larger collection

8,191 faces of the owner's phone, only as numbers. In groups of one person the average similarity was 0.43 to 0.50, in an
album the owner found to be mixed 0.35, and most of its faces were poor. Groups below 0.38 therefore count as probably
mixed; they were not checked by eye. One photo with two faces of the same person had kept two of that person's albums apart.

| Rules | Albums | Probably mixed | Main album, first person | Main album, second person |
| --- | --- | --- | --- | --- |
| Before | 239 | 33 | 714 | 749 |
| Poor faces apart, similar faces in one photo allowed | 172 | 9, not shown | 724 | 735 |

## Still to be tried

* Heat and battery on a real phone.
* Children, siblings and other collections.
