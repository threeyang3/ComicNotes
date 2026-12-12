#!/usr/bin/env python3
"""Compare worktree files against local commits. Review each match for provenance."""

import argparse
from collections import defaultdict, deque
import os
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1]
# Do not fetch missing objects even in a partial clone.
ENV = dict(os.environ, GIT_NO_LAZY_FETCH="1", GIT_ALLOW_PROTOCOL="", GIT_OPTIONAL_LOCKS="0")
DEFAULTS = ("087147a", "729c9cc3", "768e1257")
CODE = set((".dart .kt .kts .cpp .cc .c .h .hpp .swift .m .mm .java "
            ".cs .rs .js .ts .html .sh .py").split())


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, env=ENV)


def windows(data, width):
    """Ignore ASCII whitespace, common import/comment prefixes and lines under 10 bytes."""
    lines = deque(maxlen=width)
    numbers = deque(maxlen=width)
    for number, raw in enumerate(data.splitlines(), 1):
        if raw.lstrip().startswith((b"//", b"/*", b"*", b"import ", b"export ",
                                    b"part ", b"package ", b"#include", b"@override")):
            continue
        line = b"".join(raw.split())
        if len(line) >= 10:
            lines.append(line)
            numbers.append(number)
            if len(lines) == width:
                yield tuple(lines), numbers[0]


def references(refs, parser):
    blobs = {}
    for ref in refs:
        try:
            commit = git("rev-parse", "--verify", "--quiet", "--end-of-options",
                         ref + "^{commit}").decode().strip()
        except subprocess.CalledProcessError:
            parser.error(f"Local Git ref {ref!r} unavailable. Supply locally available "
                         "commits or tags. No comparison performed or network access attempted.")
        print(f"{ref} = {commit}")
        for row in git("ls-tree", "-rz", commit).split(b"\0")[:-1]:
            meta, name = row.split(b"\t", 1)
            mode, _, oid = meta.split()
            if mode.startswith(b"100"):
                # Identical content in multiple paths or revisions needs one example.
                path = f"{ref}:{os.fsdecode(name)}"
                if oid not in blobs or (Path(path).suffix.lower() in CODE
                                        and Path(blobs[oid]).suffix.lower() not in CODE):
                    blobs[oid] = path
    return blobs


def index_code(blobs, width):
    index = defaultdict(list)
    with subprocess.Popen(["git", "cat-file", "--batch"], cwd=ROOT, env=ENV,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        for oid, name in blobs.items():
            if Path(name).suffix.lower() not in CODE:
                continue
            proc.stdin.write(oid + b"\n")
            proc.stdin.flush()
            header = proc.stdout.readline().split()
            if len(header) != 3 or header[1] != b"blob":
                raise ValueError(f"Local object unavailable for {name}")
            data = proc.stdout.read(int(header[2]) + 1)
            for key, number in windows(data, width):
                locations = index[key]
                # Blobs are processed together, in line order. Keep the
                # earliest location per source, even for repeated blocks.
                if not locations or locations[-1][0] != name:
                    locations.append((name, number))
    return index


def worktree():
    names = git("ls-files", "-z", "--cached", "--others", "--exclude-standard")
    paths = sorted({Path(os.fsdecode(item)) for item in names.split(b"\0") if item})
    paths = [p for p in paths if (ROOT / p).is_file() and not (ROOT / p).is_symlink()]
    for start in range(0, len(paths), 64):
        batch = paths[start:start + 64]
        hashes = git("hash-object", "--no-filters", "--", *batch).splitlines()
        yield from zip(batch, hashes)


def main():
    parser = argparse.ArgumentParser(
        description=__doc__,
        epilog="Includes untracked files unless ignored. No fetch, checkout or writes.")
    parser.add_argument("refs", nargs="*", default=DEFAULTS,
                        help="local Git refs (default: %(default)s)")
    parser.add_argument("--lines", type=int, default=4,
                        help="consecutive significant lines per source window (default: 4)")
    parser.add_argument("--limit", type=int, default=25,
                        help="maximum source pairs to print (0 for all). Exact files always shown.")
    args = parser.parse_args()
    if args.lines < 1 or args.limit < 0:
        parser.error("--lines must be positive and --limit cannot be negative")

    blobs = references(args.refs, parser)
    index = index_code(blobs, args.lines)
    exact = set()
    pairs = []
    for path, oid in worktree():
        if oid in blobs:
            exact.add(oid)
            print(f"exact  {path}  <->  {blobs[oid]}")
        elif path.suffix.lower() in CODE:
            hits = {}
            seen = set()
            for key, line in windows((ROOT / path).read_bytes(), args.lines):
                locations = index.get(key)
                if not locations or key in seen:
                    continue
                seen.add(key)
                for other, number in locations:
                    count, first, ref_line = hits.get(other, (0, line, number))
                    hits[other] = count + 1, first, ref_line
            for other, (count, line, number) in hits.items():
                pairs.append((count, f"{path}:{line}  <->  {other}:{number}"))
    print(f"{len(exact)} distinct exact blobs. {len(pairs)} partial source pairs "
          f"by number of distinct shared {args.lines}-line windows.")
    for count, pair in sorted(pairs, reverse=True)[:args.limit or None]:
        print(f"{count:5}  {pair}")


if __name__ == "__main__":
    main()
