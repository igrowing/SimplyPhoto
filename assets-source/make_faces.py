"""Makes assets/find_faces.tflite and assets/compare_faces.tflite, with which the app groups photos by faces.

    python -m venv venv
    venv/Scripts/pip install -r assets-source/requirements.txt
    venv/Scripts/python assets-source/make_faces.py

It downloads YuNet (MIT) and SFace (Apache 2.0) from OpenCV Zoo and rebuilds them for LiteRT. Both use so few kinds of
operations that no converter is needed. At the end it checks that the new models give the same results as the old ones.
"""

import hashlib
import urllib.request
from pathlib import Path

import numpy as np
import onnx
import onnxruntime
import tensorflow as tf
from onnx import numpy_helper

_HERE = Path(__file__).parent
_ASSETS = _HERE.parent / 'assets'
_CACHE = _HERE / 'cache'
_ZOO = 'https://media.githubusercontent.com/media/opencv/opencv_zoo/48b10fa505aeb51fbd127fc60a5c660040e823b7/models'
_YUNET = (
    'face_detection_yunet/face_detection_yunet_2023mar.onnx',
    '8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4',
)
_SFACE = (
    'face_recognition_sface/face_recognition_sface_2021dec.onnx',
    '0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79',
)

# The side of the square photo in which faces are looked for, and that of the square picture of one face.
_PHOTO, _FACE = 640, 112
_STRIDES = (8, 16, 32)


def _load(model):
    name, digest = model
    path = _CACHE / Path(name).name
    if not path.exists():
        _CACHE.mkdir(exist_ok=True)
        urllib.request.urlretrieve(f'{_ZOO}/{name}', path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise SystemExit(f'{path} is not the expected file')
    return path


def _run(graph, values):
    """Runs an ONNX [graph] with TensorFlow. Pictures have their channels last here, first in ONNX."""
    weights = {item.name: numpy_helper.to_array(item) for item in graph.initializer}
    values = dict(values)

    def number(name):
        return tf.constant(weights[name])

    for node in graph.node:
        given = {item.name: onnx.helper.get_attribute_value(item) for item in node.attribute}
        source = node.input
        if node.op_type == 'Sub':
            result = values[source[0]] - number(source[1])
        elif node.op_type == 'Mul':
            result = values[source[0]] * number(source[1])
        elif node.op_type == 'Conv':
            x, kernel = values[source[0]], weights[source[1]]
            top, left, bottom, right = given['pads']
            if any(given['pads']):
                x = tf.pad(x, [[0, 0], [top, bottom], [left, right], [0, 0]])
            if given['group'] == 1:
                x = tf.nn.conv2d(x, kernel.transpose(2, 3, 1, 0), given['strides'], 'VALID')
            else:
                # Each channel has a kernel of its own.
                assert given['group'] == kernel.shape[0] and kernel.shape[1] == 1
                x = tf.nn.depthwise_conv2d(x, kernel.transpose(2, 3, 0, 1), [1, *given['strides'], 1], 'VALID')
            result = x + number(source[2]) if len(source) > 2 else x
        elif node.op_type == 'BatchNormalization':
            scale, shift, mean, variance = (weights[name] for name in source[1:5])
            factor = scale / np.sqrt(variance + given['epsilon'])
            result = values[source[0]] * tf.constant(factor) + tf.constant(shift - mean * factor)
        elif node.op_type == 'PRelu':
            x, slope = values[source[0]], weights[source[1]].reshape(-1)
            result = tf.nn.relu(x) - tf.constant(slope) * tf.nn.relu(-x)
        elif node.op_type == 'Relu':
            result = tf.nn.relu(values[source[0]])
        elif node.op_type == 'Sigmoid':
            result = tf.sigmoid(values[source[0]])
        elif node.op_type == 'Add':
            result = values[source[0]] + values[source[1]]
        elif node.op_type == 'MaxPool':
            result = tf.nn.max_pool2d(values[source[0]], given['kernel_shape'], given['strides'], 'VALID')
        elif node.op_type == 'Resize':
            x = values[source[0]]
            result = tf.repeat(tf.repeat(x, 2, axis=1), 2, axis=2)
        elif node.op_type in ('Transpose', 'Dropout'):
            # The channels are last already.
            result = values[source[0]]
        elif node.op_type == 'Reshape':
            shape = weights[source[1]]
            result = tf.reshape(values[source[0]], (1, -1, int(shape[-1])))
        elif node.op_type == 'Flatten':
            result = tf.reshape(tf.transpose(values[source[0]], (0, 3, 1, 2)), (1, -1))
        elif node.op_type == 'Gemm':
            result = tf.linalg.matmul(values[source[0]], weights[source[1]].T) + number(source[2])
        else:
            raise SystemExit(f'Unknown operation {node.op_type}')
        values[node.output[0]] = result
    return values


def _finder():
    """From a photo (1, 640, 640, 3) in red, green and blue from 0 to 255 to one row for each place where a face may be:

    its score, left, top, width and height, and x and y of right eye, left eye, nose, right and left corner of the mouth,
    in pixels.
    """
    graph = onnx.load(_load(_YUNET)).graph
    corners, sizes = [], []
    for stride in _STRIDES:
        rows, columns = np.mgrid[: _PHOTO // stride, : _PHOTO // stride]
        corners.append(np.stack([columns, rows], -1).reshape(-1, 2))
        sizes.append(np.full((len(corners[-1]), 1), stride))
    corners = tf.constant(np.concatenate(corners)[None], tf.float32)
    sizes = tf.constant(np.concatenate(sizes)[None], tf.float32)

    @tf.function(input_signature=[tf.TensorSpec((1, _PHOTO, _PHOTO, 3), tf.float32)])
    def find(photo):
        values = _run(graph, {'input': photo[..., ::-1]})
        seen, there, box, points = (
            tf.concat([values[f'{name}_{stride}'] for stride in _STRIDES], 1) for name in ('cls', 'obj', 'bbox', 'kps')
        )
        score = tf.sqrt(tf.clip_by_value(seen, 0.0, 1.0) * tf.clip_by_value(there, 0.0, 1.0))
        middle, size = (box[..., :2] + corners) * sizes, tf.exp(box[..., 2:]) * sizes
        points = (points + tf.concat([corners] * 5, -1)) * sizes
        return tf.concat([score, middle - size / 2, size, points], -1)[0]

    return find


def _comparer():
    """From a face (1, 112, 112, 3) in red, green and blue from 0 to 255 to a vector of length 1."""
    graph = onnx.load(_load(_SFACE)).graph

    @tf.function(input_signature=[tf.TensorSpec((1, _FACE, _FACE, 3), tf.float32)])
    def compare(face):
        vector = _run(graph, {'data': face})['fc1']
        return vector * tf.math.rsqrt(tf.reduce_sum(vector * vector, -1, keepdims=True))

    return compare


def _write(function, target, *, is_small):
    converter = tf.lite.TFLiteConverter.from_concrete_functions([function.get_concrete_function()])
    if is_small:
        # The weights shrink to one byte each.
        converter.optimizations = [tf.lite.Optimize.DEFAULT]
    target.write_bytes(converter.convert())
    print(f'{target.name}: {target.stat().st_size / 1e6:.2f} MB')


def _lite(path):
    interpreter = tf.lite.Interpreter(str(path))
    interpreter.allocate_tensors()
    (source,), (result,) = interpreter.get_input_details(), interpreter.get_output_details()

    def run(value):
        interpreter.set_tensor(source['index'], value)
        interpreter.invoke()
        return interpreter.get_tensor(result['index'])

    return run


def _check(finder, comparer):
    """Compares the new models with the original ones."""
    noise = np.random.default_rng(1)

    def picture(side):
        # Soft shapes, as noise alone is like no photo.
        small = noise.uniform(0, 255, (1, 7, 7, 3)).astype(np.float32)
        return tf.image.resize(small, (side, side), 'bicubic').numpy().clip(0, 255)

    old = onnxruntime.InferenceSession(str(_load(_SFACE)))
    similar = []
    for _ in range(20):
        face = picture(_FACE)
        vector = old.run(['fc1'], {'data': face.transpose(0, 3, 1, 2)})[0][0]
        similar.append(float(comparer(face)[0] @ vector / np.linalg.norm(vector)))
    print(f'compare_faces: similarity to the original at least {min(similar):.4f}')

    old = onnxruntime.InferenceSession(str(_load(_YUNET)))
    photo = picture(_PHOTO)
    names = [f'{name}_{stride}' for name in ('cls', 'obj') for stride in _STRIDES]
    parts = dict(zip(names, old.run(names, {'input': photo[..., ::-1].transpose(0, 3, 1, 2)})))
    seen, there = (np.concatenate([parts[f'{n}_{s}'] for s in _STRIDES], 1)[0, :, 0] for n in ('cls', 'obj'))
    apart = np.abs(finder(photo)[:, 0] - np.sqrt(seen.clip(0, 1) * there.clip(0, 1))).max()
    print(f'find_faces: scores differ by at most {apart:.5f}')
    if min(similar) < 0.97 or apart > 0.001:
        raise SystemExit('The new models are not the same.')


def main():
    finder, comparer = _ASSETS / 'find_faces.tflite', _ASSETS / 'compare_faces.tflite'
    _write(_finder(), finder, is_small=False)
    _write(_comparer(), comparer, is_small=True)
    _check(_lite(finder), _lite(comparer))


if __name__ == '__main__':
    main()
