#!/usr/bin/env python3
"""Japanese interface catalogue tooling.

Chinese is the source language. Visible strings go through `tr()` / `trf()`
from package:comicnotes_l10n, and the Chinese text is the key of the Japanese
catalogue in packages/comicnotes_l10n/lib/src/ja/.

Commands:
  index                 Regenerate ja_catalog.dart from the catalogue parts.
  check [PATH...]       Report Chinese literals without a Japanese entry,
                        Chinese literals with `$` interpolation (use trf),
                        and catalogue placeholder mismatches. Exit 1 on issues.
  extract PATH...       List Chinese string literals with line numbers.

Literals that are data rather than interface text (parsing patterns, sample
metadata, stored keys) are skipped when the line, or the line before, has
`// l10n-ignore`. A file containing `// l10n-ignore-file` is skipped.
"""
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOG_DIR = ROOT / 'packages/comicnotes_l10n/lib/src/ja'
INDEX = CATALOG_DIR / 'ja_catalog.dart'
DEFAULT_PATHS = ['apps/comicnotes/lib', 'packages']

NEEDS = re.compile(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff，；]')
PLACEHOLDER = re.compile(r'\{(\w+)\}')
IDENT = re.compile(r'[A-Za-z0-9_$]')


class Literal:
    __slots__ = ('start', 'end', 'line', 'end_line', 'value', 'interp')

    def __init__(self, start, end, line, end_line, value, interp):
        self.start, self.end = start, end
        self.line, self.end_line = line, end_line
        self.value, self.interp = value, interp


ESCAPES = {'n': '\n', 't': '\t', 'r': '\r', 'b': '\b', 'f': '\f', 'v': '\v'}


def lex(src):
    """Yield (start, end, value, interp) for every string literal."""
    i, n = 0, len(src)
    out = []

    def skip_comment(i):
        if src.startswith('//', i):
            j = src.find('\n', i)
            return n if j < 0 else j
        if src.startswith('/*', i):
            depth, i = 1, i + 2
            while i < n and depth:
                if src.startswith('/*', i):
                    depth, i = depth + 1, i + 2
                elif src.startswith('*/', i):
                    depth, i = depth - 1, i + 2
                else:
                    i += 1
            return i
        return None

    def read_string(i):
        """i points at optional r prefix or quote. Returns (end, value, interp)."""
        raw = src[i] == 'r'
        if raw:
            i += 1
        q = src[i]
        triple = src.startswith(q * 3, i)
        quote = q * 3 if triple else q
        i += len(quote)
        value, interp = [], False
        while i < n:
            if src.startswith(quote, i):
                return i + len(quote), ''.join(value), interp
            c = src[i]
            if not triple and c == '\n':
                return i, ''.join(value), interp
            if c == '\\' and not raw:
                d = src[i + 1] if i + 1 < n else ''
                if d in ESCAPES:
                    value.append(ESCAPES[d]); i += 2
                elif d == 'x':
                    value.append(chr(int(src[i + 2:i + 4], 16))); i += 4
                elif d == 'u':
                    if src[i + 2] == '{':
                        j = src.index('}', i)
                        value.append(chr(int(src[i + 3:j], 16))); i = j + 1
                    else:
                        value.append(chr(int(src[i + 2:i + 6], 16))); i += 6
                elif d == '\n':
                    i += 2
                else:
                    value.append(d); i += 2
                continue
            if c == '$' and not raw:
                if i + 1 < n and src[i + 1] == '{':
                    interp = True
                    j, depth = i + 2, 1
                    while j < n and depth:
                        cj = src[j]
                        com = skip_comment(j)
                        if com is not None:
                            j = com; continue
                        if cj in '\'"' or (cj == 'r' and j + 1 < n and src[j + 1] in '\'"'
                                           and not IDENT.match(src[j - 1])):
                            j, _, _ = read_string(j); continue
                        if cj == '{':
                            depth += 1
                        elif cj == '}':
                            depth -= 1
                        j += 1
                    value.append(src[i:j]); i = j
                    continue
                m = re.compile(r'[A-Za-z_][A-Za-z0-9_]*').match(src, i + 1)
                if m:
                    interp = True
                    value.append(src[i:m.end()]); i = m.end()
                    continue
            value.append(c); i += 1
        return i, ''.join(value), interp

    while i < n:
        com = skip_comment(i)
        if com is not None:
            i = com; continue
        c = src[i]
        if c in '\'"' or (c == 'r' and i + 1 < n and src[i + 1] in '\'"'
                          and (i == 0 or not IDENT.match(src[i - 1]))):
            end, value, interp = read_string(i)
            out.append((i, end, value, interp))
            i = end
            continue
        i += 1
    return out


def groups(src):
    """Adjacent string literals concatenate in Dart; merge them."""
    lits = lex(src)
    line_starts = [0] + [m.end() for m in re.finditer('\n', src)]

    def line_of(pos):
        lo, hi = 0, len(line_starts) - 1
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if line_starts[mid] <= pos:
                lo = mid
            else:
                hi = mid - 1
        return lo + 1

    merged = []
    for start, end, value, interp in lits:
        if merged:
            prev = merged[-1]
            gap = src[prev.end:start]
            gap = re.sub(r'//[^\n]*', '', gap)
            gap = re.sub(r'/\*.*?\*/', '', gap, flags=re.S)
            if gap.strip() == '':
                prev.end = end
                prev.end_line = line_of(end)
                prev.value += value
                prev.interp = prev.interp or interp
                continue
        merged.append(Literal(start, end, line_of(start), line_of(end), value, interp))
    return merged


def catalog_parts():
    return sorted(p for p in CATALOG_DIR.glob('*.dart') if p.name != INDEX.name)


def read_catalog():
    """Returns (entries, problems). entries: key -> (value, file)."""
    entries, problems = {}, []
    for path in catalog_parts():
        src = path.read_text(encoding='utf-8')
        gs = groups(src)
        seen = set()
        k = 0
        while k + 1 < len(gs):
            a, b = gs[k], gs[k + 1]
            if src[a.end:b.start].strip() == ':':
                if a.interp or b.interp:
                    problems.append(f'{path.relative_to(ROOT)}:{a.line}: catalogue entry uses $ interpolation; escape it as \\$')
                if a.value in seen:
                    problems.append(f'{path.relative_to(ROOT)}:{a.line}: duplicate key {a.value!r}')
                seen.add(a.value)
                ka, kb = set(PLACEHOLDER.findall(a.value)), set(PLACEHOLDER.findall(b.value))
                if ka != kb:
                    problems.append(f'{path.relative_to(ROOT)}:{a.line}: placeholders differ {sorted(ka)} vs {sorted(kb)} in {a.value!r}')
                entries[a.value] = (b.value, path)
                k += 2
            else:
                k += 1
    return entries, problems


def dart_files(paths):
    for raw in paths:
        p = (ROOT / raw) if not os.path.isabs(raw) else Path(raw)
        if p.is_file():
            yield p
            continue
        for dp, ds, fs in os.walk(p):
            ds[:] = [d for d in ds if d not in ('build', '.dart_tool', 'test', 'integration_test', 'example')]
            if Path(dp) == CATALOG_DIR or CATALOG_DIR in Path(dp).parents:
                continue
            for f in fs:
                if f.endswith('.dart') and not f.endswith(('.g.dart', '.freezed.dart')):
                    yield Path(dp) / f


def chinese_literals(path):
    src = path.read_text(encoding='utf-8')
    if 'l10n-ignore-file' in src:
        return []
    lines = src.split('\n')
    result = []
    for g in groups(src):
        if not NEEDS.search(g.value):
            continue
        span = lines[max(0, g.line - 2):g.end_line]
        if any('l10n-ignore' in line for line in span):
            continue
        result.append(g)
    return result


def cmd_index():
    parts = catalog_parts()
    names = []
    for path in parts:
        src = path.read_text(encoding='utf-8')
        m = re.search(r'const\s+(?:Map<String,\s*String>\s+)?(ja\w+)\s*=', src)
        if not m:
            sys.exit(f'{path}: expected `const jaName = <String, String>{{...}};`')
        names.append((path.name, m.group(1)))
    body = ['// GENERATED by tools/l10n_ja.py index. Do not edit by hand.', '']
    body += [f"import '{name}';" for name, _ in names]
    body += ['', 'Map<String, String> buildJapaneseCatalog() => {']
    body += [f'  ...{var},' for _, var in names]
    body += ['};', '']
    INDEX.write_text('\n'.join(body), encoding='utf-8')
    print(f'indexed {len(names)} catalogue parts')


def cmd_check(paths):
    entries, problems = read_catalog()
    missing = interp = 0
    for path in dart_files(paths or DEFAULT_PATHS):
        for g in chinese_literals(path):
            rel = path.relative_to(ROOT)
            if g.interp:
                interp += 1
                problems.append(f'{rel}:{g.line}: interpolated Chinese literal, use trf(): {g.value!r}')
            elif g.value not in entries:
                missing += 1
                problems.append(f'{rel}:{g.line}: no Japanese entry: {g.value!r}')
    for p in problems:
        print(p)
    print(f'catalogue entries: {len(entries)}; missing: {missing}; interpolated: {interp}; '
          f'other: {len(problems) - missing - interp}')
    return 1 if problems else 0


def cmd_extract(paths):
    entries, _ = read_catalog()
    for path in dart_files(paths):
        for g in chinese_literals(path):
            mark = 'I' if g.interp else ('ok' if g.value in entries else '--')
            print(f'{path.relative_to(ROOT)}:{g.line} [{mark}] {g.value!r}')


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    cmd, rest = sys.argv[1], sys.argv[2:]
    if cmd == 'index':
        cmd_index()
    elif cmd == 'check':
        sys.exit(cmd_check(rest))
    elif cmd == 'extract':
        cmd_extract(rest)
    else:
        sys.exit(__doc__)
