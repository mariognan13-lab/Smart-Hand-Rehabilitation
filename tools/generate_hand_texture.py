"""Bake a 4096px skin detail atlas for the bundled hand. Requires numpy and Pillow."""

import json
import struct
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter


ROOT = Path(__file__).resolve().parents[1]
SIZE = 4096


def main():
    source = (ROOT / 'assets/hand/right.glb').read_bytes()
    json_size = struct.unpack_from('<I', source, 12)[0]
    document = json.loads(source[20:20 + json_size])
    binary = memoryview(source)[28 + json_size:]

    def accessor(index):
        description = document['accessors'][index]
        view = document['bufferViews'][description['bufferView']]
        count = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[description['type']]
        dtype = {5121: '<u1', 5123: '<u2', 5126: '<f4'}[description['componentType']]
        return np.frombuffer(binary, dtype=dtype, count=description['count'] * count,
                             offset=view.get('byteOffset', 0) + description.get('byteOffset', 0)
                             ).reshape(-1, count)

    primitive = document['meshes'][0]['primitives'][0]
    attributes = primitive['attributes']
    positions = accessor(attributes['POSITION'])
    normals = accessor(attributes['NORMAL'])
    uv = accessor(attributes['TEXCOORD_0']) * (SIZE - 1)
    faces = accessor(primitive['indices']).reshape(-1, 3)
    joints = np.array([document['nodes'][i]['translation']
                       for i in document['skins'][0]['joints']])
    down = joints[0] - joints[11]
    down /= np.linalg.norm(down)
    spread = joints[21] - joints[6]
    right = spread - down * np.dot(spread, down)
    right /= np.linalg.norm(right)
    basis = np.array([right, down, np.cross(down, right)]).T
    positions = (positions - joints[0]) @ basis * 1000
    normals = normals @ basis
    joints = (joints - joints[0]) @ basis * 1000
    chains = [[1, 2, 3, 4], [6, 7, 8, 9], [11, 12, 13, 14],
              [16, 17, 18, 19], [21, 22, 23, 24]]
    # Albedo is independent of the live pose and the studio lighting.
    atlas = np.full((SIZE, SIZE, 3), [226, 170, 139], dtype=np.uint8)
    mask = np.zeros((SIZE, SIZE), dtype=np.uint8)
    for face in faces:
        a, b, c = uv[face]
        lo = np.maximum(np.floor(np.min(uv[face], axis=0)).astype(int), 0)
        hi = np.minimum(np.ceil(np.max(uv[face], axis=0)).astype(int), SIZE - 1)
        xx, yy = np.meshgrid(np.arange(lo[0], hi[0] + 1), np.arange(lo[1], hi[1] + 1))
        determinant = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        if abs(determinant) < 1e-6:
            continue
        u = ((xx - a[0]) * (c[1] - a[1]) - (yy - a[1]) * (c[0] - a[0])) / determinant
        v = ((b[0] - a[0]) * (yy - a[1]) - (b[1] - a[1]) * (xx - a[0])) / determinant
        inside = (u >= -0.002) & (v >= -0.002) & (u + v <= 1.002)
        p = (positions[face[0]] + u[..., None] * (positions[face[1]] - positions[face[0]])
             + v[..., None] * (positions[face[2]] - positions[face[0]]))
        n = (normals[face[0]] + u[..., None] * (normals[face[1]] - normals[face[0]])
             + v[..., None] * (normals[face[2]] - normals[face[0]]))
        x, y, z = p[..., 0], p[..., 1], p[..., 2]
        dorsal = np.clip((n[..., 2] - 0.1) * 2, 0, 1)
        # Position-based detail stays attached to the surface across UV seams.
        pores = np.sin(x * 12.1 + np.sin(y * 9.3)) * np.sin(y * 14.7 + z * 8.1)
        grain = np.sin(x * 2.3 + y * 3.7) * np.sin(y * 2.1 - z * 4.1)
        mottling = np.sin(x * 0.27 + y * 0.31) * np.sin(y * 0.19 + z * 0.23)
        crease = np.zeros_like(x)
        for chain in chains:
            for index in (0, 1, 2):
                pivot = joints[chain[index]]
                axis = joints[chain[index + 1]] - pivot
                axis /= np.linalg.norm(axis)
                local = p - pivot
                along = local @ axis
                across = local @ np.array([-axis[1], axis[0], 0])
                width = 9.5 if index == 0 else 7
                envelope = np.exp(-((across / width) ** 6))
                envelope *= np.exp(-((local[..., 2] / 13) ** 6))
                for offset, strength in ((-1.0, 5), (0.8, 8), (2.8, 3)):
                    ripple = along - offset - 0.2 * np.sin(across * 0.8)
                    crease += strength * np.exp(-(ripple / 0.28) ** 2) * envelope * dorsal
        detail = pores * 0.85 + grain * 0.65 + mottling * 1.1 - crease * 0.65
        rgb = np.stack([228 + detail, 174 + detail, 145 + detail], axis=-1)
        for finger, chain in enumerate(chains):
            distal = joints[chain[2]]
            length = joints[chain[3]] - distal
            forward = length / np.linalg.norm(length)
            sideways = np.array([-forward[1], forward[0], 0])
            sideways /= np.linalg.norm(sideways)
            top = np.cross(forward, sideways)
            local = p - distal
            along = (local @ forward) / np.linalg.norm(length)
            across = (local @ sideways) / [7.0, 5.4, 5.6, 5.2, 4.1][finger]
            # Rounded nail plate, cuticle and a narrow free edge at the tip.
            shape = ((along - 0.60) / 0.40) ** 6 + across ** 4
            facing = np.clip(((n @ top) - 0.3) / 0.25, 0, 1)
            plate = np.clip((1.04 - shape) / 0.10, 0, 1) * facing
            free_edge = np.clip((along - 0.91) / 0.045, 0, 1)
            lunula = np.exp(-((along - 0.28) / 0.09) ** 2) * np.exp(-(across / 0.55) ** 4)
            nail = np.stack([240 + free_edge * 6, 204 + free_edge * 27 + lunula * 9,
                             188 + free_edge * 35 + lunula * 9], axis=-1)
            nail += (np.sin(across * 82) * 0.6)[..., None]
            rgb = rgb * (1 - plate[..., None]) + nail * plate[..., None]
            cuticle = np.exp(-((shape - 1.07) / 0.09) ** 2) * facing
            rgb -= cuticle[..., None] * np.array([3, 6, 5])
        tile = atlas[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1]
        tile[inside] = np.clip(rgb[inside], 0, 255).astype(np.uint8)
        mask[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1][inside] = 255

    # Extend island borders for bilinear filtering without visible seams.
    for _ in range(4):
        expanded = np.asarray(Image.fromarray(mask).filter(ImageFilter.MaxFilter(3)))
        edge = (expanded > 0) & (mask == 0)
        for axis, shift in ((0, 1), (0, -1), (1, 1), (1, -1)):
            valid = edge & (np.roll(mask, shift, axis=axis) > 0)
            atlas[valid] = np.roll(atlas, shift, axis=axis)[valid]
        mask = expanded.copy()
    path = ROOT / 'assets/hand/skin_detail_4k.png'
    Image.fromarray(atlas).save(path, optimize=True)
    print(f'Wrote {path.name}, {SIZE} × {SIZE}, {path.stat().st_size:,} bytes')


if __name__ == '__main__':
    main()
