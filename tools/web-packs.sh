#!/bin/sh
# Builds the downloadable model packs of the browser build into build/web/ next to index.pck:
#   packs/<folder>_<model>.pck   one 0 A.D. model (assets/zeroad/{bridges,fauna,flora,structures}/<model>.glb) with its textures
#   packs/q_<pack>_<model>.pck   one Quaternius model (assets/quaternius/{nature,trees,animated-*,buildings,willow,farm-animals}/Models/)
#                                (characters and item icons stay in index.pck: they are shown before any server answers)
#   asset-packs.json             every pack: file, size, SHA-256 and the model it holds (read by scripts/asset_packs.gd)
# The page starts from the small index.pck; the game downloads the packs it needs for the place the player is at and for the places
# he is going to (scripts/asset_packs.gd), keeps them in the browser's storage under a name with the hash and mounts them.
# One preset per model is added to export_presets.cfg for the time of the export (the file is restored afterwards).
# Run after `--export-release Web` (Makefile build-web, debian/rules).   GODOT=godot4 JOBS=3 tools/web-packs.sh
set -eu
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot4}"
JOBS="${JOBS:-3}"
mkdir -p build/web/packs
rm -f build/web/packs/*.pck
cp export_presets.cfg build/export_presets.cfg.orig
trap 'cp build/export_presets.cfg.orig export_presets.cfg' EXIT INT TERM
python3 - <<'PY'
import pathlib
zeroad = ("bridges", "fauna", "flora", "structures")
quaternius = ("nature", "trees", "animated-animal-pack", "animated-fish-bundle", "buildings", "willow", "farm-animals")
models = [p for f in zeroad for p in sorted(pathlib.Path("assets/zeroad", f).glob("*.glb"))]
models += [p for f in quaternius for p in sorted(pathlib.Path("assets/quaternius", f, "Models").glob("*.glb"))]
cfg = pathlib.Path("export_presets.cfg")
text = cfg.read_text().rstrip("\n") + "\n"
names = []
for index, glb in enumerate(models):
    name = ("q_%s_%s" % (glb.parent.parent.name, glb.stem)) if glb.parts[1] == "quaternius" else ("%s_%s" % (glb.parent.name, glb.stem))
    names.append(name)
    number = 5 + index
    text += '''
[preset.%d]

name="Web pack %s"
platform="Web"
runnable=false
export_filter="resources"
export_files=PackedStringArray("res://%s")
include_filter=""
exclude_filter=""
export_path="build/web/packs/%s.pck"

[preset.%d.options]

variant/extensions_support=false
variant/thread_support=false
vram_texture_compression/for_desktop=true
vram_texture_compression/for_mobile=false
''' % (number, name, glb.as_posix(), name, number)
cfg.write_text(text)
pathlib.Path("build/web-pack-names.txt").write_text("\n".join(names) + "\n")
pathlib.Path("build/web-pack-models.txt").write_text("\n".join("%s\t%s" % (n, g.as_posix()) for n, g in zip(names, models)) + "\n")
PY
# the project is opened once for each export: a few at a time, the cache in .godot is only read
xargs -P "$JOBS" -I{} sh -c '"$0" --headless --path . --export-pack "Web pack {}" "build/web/packs/{}.pck" >"build/web/packs/{}.log" 2>&1 || { echo "export of {} failed (build/web/packs/{}.log)" >&2; exit 255; }' "$GODOT" < build/web-pack-names.txt
cp build/export_presets.cfg.orig export_presets.cfg
rm -f build/web/packs/*.log
# Every export carries the project's own files (project settings, icon, splash, UID cache): a model pack must not bring them,
# they would replace those of the base package when it is mounted. They are cut out of each pack.
python3 - <<'PY'
import pathlib, struct
DROP = (".godot/global_script_class_cache.cfg", ".godot/uid_cache.bin", "project.binary", "assets/branding/")
for f in sorted(pathlib.Path("build/web/packs").glob("*.pck")):
    data = f.read_bytes()
    magic, version, _maj, _min, _patch, flags = struct.unpack("<4s5I", data[:24])
    # Godot 4.8 writes PCK v4; for these unencrypted, non-sparse packs its
    # header and directory layout matches v3.
    assert magic == b"GDPC" and version in (3, 4) and flags & 2 and not flags & 5, "unexpected pack format in %s" % f
    file_base, dir_offset = struct.unpack("<QQ", data[24:40])
    count = struct.unpack("<I", data[dir_offset:dir_offset + 4])[0]
    at = dir_offset + 4
    kept = []
    for _ in range(count):
        length = struct.unpack("<I", data[at:at + 4])[0]
        raw = data[at + 4:at + 4 + length]
        path = raw.rstrip(b"\0").decode()
        offset, size = struct.unpack("<QQ", data[at + 4 + length:at + 20 + length])
        md5 = data[at + 20 + length:at + 36 + length]
        entry_flags = data[at + 36 + length:at + 40 + length]
        at += 40 + length
        if not path.startswith(DROP):
            kept.append((raw, data[file_base + offset:file_base + offset + size], md5, entry_flags))
    body = bytearray()
    table = bytearray(struct.pack("<I", len(kept)))
    for raw, blob, md5, entry_flags in kept:
        body += b"\0" * (-len(body) % 16)
        table += struct.pack("<I", len(raw)) + raw + struct.pack("<QQ", len(body), len(blob)) + md5 + entry_flags
        body += blob
    head = bytearray(data[:file_base])
    head[32:40] = struct.pack("<Q", file_base + len(body))
    f.write_bytes(bytes(head) + bytes(body) + bytes(table))
PY
python3 - <<'PY'
import hashlib, json, pathlib
packs = {}
for line in pathlib.Path("build/web-pack-models.txt").read_text().splitlines():
    name, glb = line.split("\t")
    f = pathlib.Path("build/web/packs/%s.pck" % name)
    data = f.read_bytes()
    packs[name] = {"file": "packs/" + f.name, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(), "models": ["res://" + glb]}
pathlib.Path("build/web/asset-packs.json").write_text(json.dumps({"version": 2, "packs": packs}, separators=(",", ":")) + "\n")
print("%d packs, %.1f MB" % (len(packs), sum(p["bytes"] for p in packs.values()) / 1e6))
PY
