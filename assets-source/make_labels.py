"""Makes assets/labels.tflite and assets/labels.bin, with which the app recognizes what is in photos.

    python -m venv venv
    venv/Scripts/pip install -r assets-source/requirements.txt
    venv/Scripts/python assets-source/make_labels.py

With --words only the words are made again, not the model.

The first run downloads the weights of TinyCLIP and looks at about 13 000 photos from the internet (4 GB). What later runs
need is kept in assets-source/cache, which git ignores. The words are in labels.txt. After a change the app recognizes all photos again.
"""

import hashlib
import json
import struct
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
import tensorflow as tf

import tinyclip
from sample import draw_sample, load_photos

_HERE = Path(__file__).parent
_ASSETS = _HERE.parent / 'assets'
_PHRASES = ('{}', 'a photo of a {}', 'a photo of the {}', 'a close-up photo of a {}', 'a photo of {}')

# Of the photos that get a word, at least this part must show it. Photos that nobody labelled count as wrong although
# many of them do show it, so in truth it is more.
_PRECISION, _LEAST_PRECISION = 0.6, 0.4

# How common a thing is taken to be, at least and at most. Who has photos of volcanoes has more than one, and nobody has
# as many cars as the sample.
_RAREST, _MOST_COMMON = 0.002, 0.05


def _model_version():
    # The file itself differs in a few bytes each time it is made.
    return hashlib.sha256(Path(tinyclip.__file__).read_bytes()).hexdigest()[:12]


def read_words():
    words = []
    for line in (_HERE / 'labels.txt').read_text(encoding='utf-8').splitlines():
        if line.strip() and not line.startswith('#'):
            name, asked, classes, general, *limit = (cell.strip() for cell in line.split('|'))
            asked = [part.strip() for part in (asked or name).split(',')]
            words.append((name, asked, classes.split(', '), general, float(limit[0]) if limit else None))
    return words


def encode_words(words):
    """One vector for each word: the middle of all phrases with it."""
    texts = [phrase.format(asked) for word in words for asked in word[1] for phrase in _PHRASES]
    vectors = iter(tinyclip.encode_texts(texts))
    middles = [np.mean([next(vectors) for _ in range(len(word[1]) * len(_PHRASES))], axis=0) for word in words]
    return np.stack([middle / np.linalg.norm(middle) for middle in middles])


def encode_photos(model, names):
    """The vectors the app will get for these photos, computed with the same file. Zeros for a photo that is not there.

    They are kept, as loading and looking at all photos takes a quarter of an hour.
    """
    store = tinyclip.CACHE / f'seen-{_model_version()}.npz'
    known = {}
    if store.exists():
        with np.load(store) as old:
            known = dict(zip(old['names'].tolist(), old['seen']))

    def encode(part):
        interpreter = tf.lite.Interpreter(str(model), num_threads=1)
        interpreter.allocate_tensors()
        (source,), (target,) = interpreter.get_input_details(), interpreter.get_output_details()
        found = []
        for photo in load_photos(part):
            if photo is not None:
                interpreter.set_tensor(source['index'], photo[None].astype(np.float32) / 255)
                interpreter.invoke()
            found.append(interpreter.get_tensor(target['index'])[0] * (photo is not None))
        return found

    missing = [name for name in names if name not in known]
    if missing:
        parts = [missing[i : i + 100] for i in range(0, len(missing), 100)]
        with ThreadPoolExecutor(4) as pool:
            for part, found in zip(parts, pool.map(encode, parts)):
                known.update(zip(part, found))
        np.savez(store, names=list(known), seen=np.stack(list(known.values())))
    return np.stack([known[name] for name in names])


def measure(fits, truth, drawn, common, given):
    """Usual fit, its spread, the limit and the part of the photos found with it, for each word."""
    fits = fits - fits.mean(1, keepdims=True)
    mean, spread = fits[:drawn].mean(0), fits[:drawn].std(0)
    fits = (fits - mean) / spread
    result = []
    for i, share in enumerate(np.clip(common, _RAREST, _MOST_COMMON)):
        right = np.sort(fits[truth[:, i], i])[::-1]
        wrong = np.sort(fits[:drawn][~truth[:drawn, i], i])
        if given[i] is not None:
            result.append((mean[i], spread[i], given[i], (right >= given[i]).mean()))
            continue
        if len(right) == 0:
            result.append((mean[i], spread[i], np.inf, 0))
            continue
        found = np.arange(1, len(right) + 1) / len(right)
        # Nothing wrong in the sample does not mean never.
        mistakes = np.maximum(len(wrong) - np.searchsorted(wrong, right), 0.5) / len(wrong)
        precision = share * found / (share * found + (1 - share) * mistakes)
        # As many as possible, or for a difficult word those that are right most often.
        good = np.nonzero(precision >= min(_PRECISION, precision.max()))[0][-1]
        limit = right[good] if precision[good] >= _LEAST_PRECISION else np.inf
        result.append((mean[i], spread[i], limit, found[good]))
    return result


def main():
    words = read_words()
    model = _ASSETS / 'labels.tflite'
    if '--words' not in sys.argv:
        tinyclip.convert(model)
    vectors = np.round(encode_words(words) * 400).clip(-127, 127).astype(np.int8)
    names, truth, drawn, common = draw_sample([word[2] for word in words])
    seen = encode_photos(model, names)
    there = seen.any(axis=1)
    drawn = int(there[:drawn].sum())
    seen, truth = seen[there], truth[there]
    unit = vectors / np.linalg.norm(vectors.astype(np.float32), axis=1, keepdims=True)
    limits = measure(seen @ unit.T, truth, drawn, common, [word[4] for word in words])
    if '--report' in sys.argv:
        np.savez(tinyclip.CACHE / 'report.npz', seen=seen, vectors=vectors, truth=truth, drawn=drawn, common=common)
    weak = [f'{word[0]} {limit[3]:.0%}' for word, limit in zip(words, limits) if limit[3] < 0.1]
    print(f'{len(words)} words. Found in less than a tenth of the photos that show them: {", ".join(weak) or "none"}')
    if any(np.isinf(limit[2]) for limit in limits):
        sys.exit('Words that cannot be told apart must leave labels.txt. Nothing was written.')
    rows = [
        [word[0], word[3], round(float(mean), 5), round(float(spread), 5), round(float(limit), 3)]
        for word, (mean, spread, limit, _) in zip(words, limits)
    ]
    version = hashlib.sha256((_model_version() + json.dumps(rows)).encode() + vectors.tobytes()).hexdigest()[:12]
    head = json.dumps({'version': version, 'length': vectors.shape[1], 'labels': rows}, separators=(',', ':')).encode()
    (_ASSETS / 'labels.bin').write_bytes(struct.pack('<I', len(head)) + head + vectors.tobytes())
    print(f'Written. Version {version}')


if __name__ == '__main__':
    main()
