"""TinyCLIP ViT-8M/16 (MIT license) from its published weights: the image and the text encoder."""

import math
import urllib.request
from pathlib import Path

import numpy as np
import tensorflow as tf
from safetensors.numpy import load_file
from tokenizers import Tokenizer

_REVISION = 'a2a8c6eaa2549ad66eb7c31b85022bf58273a26c'
_SOURCE = f'https://huggingface.co/wkcn/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M/resolve/{_REVISION}'
CACHE = Path(__file__).parent / 'cache'

SIDE = 224
MEAN = (0.48145466, 0.4578275, 0.40821073)
SPREAD = (0.26862954, 0.26130258, 0.27577711)

_HEADS = 4


def cached(name, url):
    """The file at [url], downloaded once."""
    file = CACHE / name
    if not file.exists():
        file.parent.mkdir(parents=True, exist_ok=True)
        part = file.with_suffix('.part')
        urllib.request.urlretrieve(url, part)
        part.rename(file)
    return file


def _weights():
    return load_file(cached('model.safetensors', f'{_SOURCE}/model.safetensors'))


class _Encoder:
    def __init__(self, weights, part):
        self._weights = weights
        self._part = part
        prefix = f'{part}.encoder.layers.'
        self._layers = 1 + max(int(key[len(prefix):].split('.')[0]) for key in weights if key.startswith(prefix))

    def _get(self, name):
        return tf.constant(self._weights[f'{self._part}.{name}'])

    def _linear(self, x, name):
        return tf.linalg.matmul(x, self._get(f'{name}.weight'), transpose_b=True) + self._get(f'{name}.bias')

    def _norm(self, x, name):
        mean = tf.reduce_mean(x, -1, keepdims=True)
        variance = tf.reduce_mean(tf.math.squared_difference(x, mean), -1, keepdims=True)
        return (x - mean) * tf.math.rsqrt(variance + 1e-5) * self._get(f'{name}.weight') + self._get(f'{name}.bias')

    def _run(self, x, length, mask=None):
        width = x.shape[-1]
        size = width // _HEADS

        def split(value):
            return tf.transpose(tf.reshape(value, (-1, length, _HEADS, size)), (0, 2, 1, 3))

        for i in range(self._layers):
            name = f'encoder.layers.{i}'
            y = self._norm(x, f'{name}.layer_norm1')
            query, key, value = (split(self._linear(y, f'{name}.self_attn.{p}_proj')) for p in 'qkv')
            weights = tf.linalg.matmul(query, key, transpose_b=True) / math.sqrt(size)
            if mask is not None:
                weights += mask
            y = tf.transpose(tf.linalg.matmul(tf.nn.softmax(weights), value), (0, 2, 1, 3))
            x += self._linear(tf.reshape(y, (-1, length, width)), f'{name}.self_attn.out_proj')
            y = self._linear(self._norm(x, f'{name}.layer_norm2'), f'{name}.mlp.fc1')
            x += self._linear(tf.nn.gelu(y), f'{name}.mlp.fc2')
        return x


def image_encoder():
    """A function from photos (n, 224, 224, 3), with values from 0 to 1, to vectors of length 1."""
    weights = _weights()
    encoder = _Encoder(weights, 'vision_model')
    kernel = tf.constant(weights['vision_model.embeddings.patch_embedding.weight'].transpose(2, 3, 1, 0))
    start = tf.constant(weights['vision_model.embeddings.class_embedding'][None, None])
    positions = tf.constant(weights['vision_model.embeddings.position_embedding.weight'][None])
    projection = tf.constant(weights['visual_projection.weight'])

    def encode(photos):
        x = (photos - tf.constant(MEAN)) / tf.constant(SPREAD)
        x = tf.nn.conv2d(x, kernel, kernel.shape[0], 'VALID')
        x = tf.reshape(x, (-1, positions.shape[1] - 1, positions.shape[2]))
        x = tf.concat([tf.repeat(start, tf.shape(x)[0], axis=0), x], 1) + positions
        x = encoder._run(encoder._norm(x, 'pre_layrnorm'), positions.shape[1])
        x = tf.linalg.matmul(encoder._norm(x[:, 0], 'post_layernorm'), projection, transpose_b=True)
        return x * tf.math.rsqrt(tf.reduce_sum(x * x, -1, keepdims=True))

    return encode


def encode_texts(texts):
    """One vector of length 1 for each text."""
    weights = _weights()
    encoder = _Encoder(weights, 'text_model')
    tokenizer = Tokenizer.from_file(str(cached('tokenizer.json', f'{_SOURCE}/tokenizer.json'))).compile()
    tokens = [tokenizer.encode(text).ids for text in texts]
    # No word sees those after it, so nothing needs to be longer than the longest text.
    length = max(map(len, tokens))
    ids = np.array([row + [0] * (length - len(row)) for row in tokens], np.int32)
    x = tf.gather(encoder._get('embeddings.token_embedding.weight'), ids)
    x += encoder._get('embeddings.position_embedding.weight')[:length]
    mask = np.triu(np.full((length, length), -1e9, np.float32), 1)
    x = encoder._norm(encoder._run(x, length, mask), 'final_layer_norm')
    x = tf.gather(x, [len(row) - 1 for row in tokens], batch_dims=1).numpy() @ weights['text_projection.weight'].T
    return x / np.linalg.norm(x, axis=1, keepdims=True)


def convert(target):
    """Writes the image encoder for LiteRT, its weights shrunk to one byte each."""
    encode = tf.function(image_encoder(), input_signature=[tf.TensorSpec((1, SIDE, SIDE, 3), tf.float32)])
    converter = tf.lite.TFLiteConverter.from_concrete_functions([encode.get_concrete_function()])
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    Path(target).write_bytes(converter.convert())


