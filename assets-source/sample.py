"""Photos from Open Images (annotations CC BY 4.0, photos CC BY 2.0) to measure the labels with.

Only numbers go into the app. The photos are not kept.
"""

import csv
import io
import random
import urllib.request
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PIL import Image

from tinyclip import CACHE, SIDE, cached

_TABLES = 'https://storage.googleapis.com/openimages/v7/oidv7'
_PHOTOS = 'https://open-images-dataset.s3.amazonaws.com'
_PARTS = {'val': 'validation', 'test': 'test'}
_RANDOM = 5000
_EXTRA = 30


def _verified():
    """(part, photo) by class, for what people confirmed."""
    found = defaultdict(set)
    for part in _PARTS:
        name = f'{part}-annotations-human-imagelabels.csv'
        with open(cached(name, f'{_TABLES}-{name}'), encoding='utf-8', newline='') as file:
            for photo, _, label, confidence in csv.reader(file):
                if confidence in ('1', '1.0'):
                    found[label].add((part, photo))
    return found


def _classes():
    named = defaultdict(set)
    with open(cached('class-descriptions.csv', f'{_TABLES}-class-descriptions.csv'), encoding='utf-8') as file:
        for label, name in csv.reader(file):
            named[name.lower()].add(label)
    return named


def _load(key):
    part, photo = key
    try:
        with urllib.request.urlopen(f'{_PHOTOS}/{_PARTS[part]}/{photo}.jpg', timeout=30) as answer:
            image = Image.open(io.BytesIO(answer.read())).convert('RGB')
    except OSError:
        return None
    # The whole photo, squeezed into a square: what lies at the edge counts too.
    return np.asarray(image.resize((SIDE, SIDE), Image.Resampling.BICUBIC, reducing_gap=3))


def draw_sample(wanted):
    """The keys of the photos, which of them show which entry, how many at the beginning were drawn at random, and how
    common each entry is among all photos.

    [wanted] holds the names of the classes in Open Images for each entry.
    """
    found, named = _verified(), _classes()
    shows = [set().union(*(found[c] for n in names for c in named[n.lower()])) for names in wanted]
    everything = sorted(set().union(*found.values()))
    chosen = random.Random(1).sample(everything, _RANDOM)
    known = set(chosen)
    for names, photos in zip(wanted, shows):
        # The same photos for a word, whatever the others are.
        for key in random.Random(' '.join(names)).sample(sorted(photos), min(_EXTRA, len(photos))):
            if key not in known:
                known.add(key)
                chosen.append(key)
    truth = np.array([[key in photos for photos in shows] for key in chosen])
    common = np.array([len(photos) / len(everything) for photos in shows])
    return ['/'.join(key) for key in chosen], truth, _RANDOM, common


def load_photos(names):
    """The photos with these keys, `None` for those that cannot be loaded."""
    with ThreadPoolExecutor(24) as pool:
        return list(pool.map(_load, (name.split('/') for name in names)))
