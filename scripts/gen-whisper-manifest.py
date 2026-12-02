#!/usr/bin/env python3
"""Генерирует WhisperModelManifest.swift из папки staging и сверяет хэши LFS-файлов с Hugging Face."""
import hashlib, json, os, sys
staging, tree_path, out = sys.argv[1], sys.argv[2], sys.argv[3]
variant = "openai_whisper-large-v3-v20240930_turbo"
tree = {e['path'].split('/', 1)[1]: e for e in json.load(open(tree_path)) if e['type'] == 'file'}
paths = sorted(tree) + ["tokenizer.json", "tokenizer_config.json"]
rows, dirs = [], set()
for rel in paths:
    full = os.path.join(staging, rel)
    h = hashlib.sha256()
    with open(full, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    digest, size = h.hexdigest(), os.path.getsize(full)
    if rel in tree:
        assert size == tree[rel]['size'], (rel, size, tree[rel]['size'])
        lfs = tree[rel].get('lfs')
        if lfs:  # у LFS-файлов oid на Hugging Face — это sha256
            assert lfs['oid'] == digest, ("LFS mismatch", rel)
    rows.append((rel, size, digest))
    parts = rel.split('/')[:-1]
    for i in range(1, len(parts) + 1):
        dirs.add('/'.join(parts[:i]))
top = sorted(d for d in dirs if '/' not in d)
with open(out, 'w') as f:
    f.write("// Сгенерировано scripts/gen-whisper-manifest.py. Не править вручную.\n")
    f.write(f"// Модель: argmaxinc/whisperkit-coreml @ 0f63a7800b00dd0226abd051b906c246e1907482 / {variant}\n")
    f.write("// Токенайзер: openai/whisper-large-v3 @ 06f233fe06e710322aca913c1bc4249a0d71fce1\n\n")
    f.write("enum WhisperModelManifest {\n    static let strictDirectories: [String] = [\n")
    for d in top:
        f.write(f'        "{d}",\n')
    f.write("    ]\n\n    static let files: [WhisperModelFile] = [\n")
    for rel, size, digest in rows:
        f.write(f'        WhisperModelFile(relativePath: "{rel}", size: {size}, sha256: "{digest}"),\n')
    f.write("    ]\n}\n")
print(len(rows), "files,", sum(r[1] for r in rows), "bytes; LFS hashes matched")
