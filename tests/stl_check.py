"""Check the exported reference plate without linking Open CASCADE."""
import collections
import math
import pathlib
import struct
import sys

data = pathlib.Path(sys.argv[1]).read_bytes()
count = struct.unpack_from("<I", data, 80)[0]
assert len(data) == 84 + count * 50
edges = collections.Counter()
vertices = []
volume = 0.0
for _, _, _, *row in struct.iter_unpack("<12fH", data[84:]):
    a, b, c = (tuple(row[i:i+3]) for i in (0, 3, 6))
    assert len({a, b, c}) == 3
    vertices.extend((a, b, c))
    edges.update(((a, b), (b, c), (c, a)))
    volume += (
        a[0] * (b[1] * c[2] - b[2] * c[1])
        + a[1] * (b[2] * c[0] - b[0] * c[2])
        + a[2] * (b[0] * c[1] - b[1] * c[0])
    ) / 6
assert all(n == 1 and edges[b, a] == 1 for (a, b), n in edges.items())
assert [max(axis) - min(axis) for axis in zip(*vertices)] == [60, 40, 10]
assert abs(volume - (24000 - 160 * math.pi)) < 5
print(f"STL: {count} triangles, closed, 60 × 40 × 10 mm.")
