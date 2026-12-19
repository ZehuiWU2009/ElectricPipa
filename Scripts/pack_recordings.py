# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""Pack the cut recordings into one archive, ready to be copied to a drive.

The archive holds every batch that has been cut: the wav files themselves, the
manifest that says where each one came from, and the session notes that
record how the batch was recorded. The originals stay where they are; this is
a copy, so nothing is moved and nothing can be lost by the packing.

The manifest and the session notes travel with the audio on purpose. A wav
file on its own says a note was played; the manifest says which take it was
and how long it ran for, and the session notes say what the microphone was
doing. Without them the archive is a folder of sounds with no history.

A checksum of every file is written next to the archive, so that the copy on
the drive can be checked against the copy here without playing anything.
"""
import hashlib
import json
import os
import sys
import zipfile

RECORDINGS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'Recordings')

#: The batches that have been cut. The three before ZOOM0017 were never
#: cut: they are the originals of the very first session.
CUT_BATCHES = ['ZOOM0017', 'ZOOM0020', 'ZOOM0025', 'ZOOM0027', 'ZOOM0028',
               'ZOOM0029', 'ZOOM0030', 'ZOOM0033', 'ZOOM0034', 'ZOOM0036']

#: What is taken from each batch. The session notes sit next to the split
#: directory rather than inside it, and they are what makes the archive
#: readable later.
TAKE_FROM_BATCH = ['split', 'session.md']


def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def collect():
    """Every file that goes into the archive, as (archive path, source path)."""
    items = []
    for batch in CUT_BATCHES:
        base = os.path.join(RECORDINGS, batch)
        if not os.path.isdir(base):
            print(f'  ! {batch} 不存在，跳过', file=sys.stderr)
            continue
        for part in TAKE_FROM_BATCH:
            src = os.path.join(base, part)
            if os.path.isfile(src):
                items.append((f'{batch}/{os.path.basename(src)}', src))
            elif os.path.isdir(src):
                for name in sorted(os.listdir(src)):
                    if name.startswith('.'):
                        continue
                    items.append((f'{batch}/{part}/{name}',
                                  os.path.join(src, name)))
    return items


def main():
    out_path = sys.argv[1] if len(sys.argv) > 1 else \
        '/private/tmp/ElectricPipa_recordings_cut.zip'
    items = collect()
    if not items:
        print('没有可打包的文件', file=sys.stderr)
        return 1

    total_bytes = sum(os.path.getsize(src) for _, src in items)
    print(f'打包 {len(items)} 个文件，{total_bytes / 1024 / 1024:.1f} MB')
    print(f'输出：{out_path}')

    # The archive is written without compression: the audio is already
    # compressed in the sense that matters, and storing it keeps the packing
    # quick and the copy to the drive simple.
    with zipfile.ZipFile(out_path, 'w', compression=zipfile.ZIP_STORED,
                         allowZip64=True) as zf:
        for arc, src in items:
            zf.write(src, arc)

    # The checksum list goes next to the archive, so the copy on the drive can
    # be checked without unzipping it.
    checks = []
    for arc, src in items:
        checks.append({'path': arc, 'bytes': os.path.getsize(src),
                       'sha256': sha256(src)})
    manifest = {
        'description': 'ElectricPipa cut recordings, every cut batch',
        'batches': CUT_BATCHES,
        'file_count': len(items),
        'total_bytes': total_bytes,
        'archive': os.path.basename(out_path),
        'archive_sha256': sha256(out_path),
        'files': checks,
    }
    with open(out_path + '.manifest.json', 'w') as fh:
        json.dump(manifest, fh, indent=1)

    print(f'校验清单：{out_path}.manifest.json')
    print(f'打包完成，{os.path.getsize(out_path) / 1024 / 1024:.1f} MB')
    return 0


if __name__ == '__main__':
    sys.exit(main())
