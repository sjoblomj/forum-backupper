#!/usr/bin/env python3
"""Asset path helpers, shared by lib/sync_assets.py and the shell functions in
lib/assets.sh, which call this file so both compute the same paths.

Usage: lib/assets.py <command> <args>...
  post-local-filename <post_id> <kind> <url> [filename_hint]
  assets-relpath <url>
  relpath-after-segment <url> <root> <marker>...   (exit 1 when no marker matches)
  url-basename <url>
  short-hash <url>
  truncate-filename <prefix> <name>
"""
import hashlib
import os
import re
import sys
import urllib.parse

MAX_NAME_BYTES = 255


def _b(text):
    return text.encode("utf-8", "surrogateescape")


def _s(data):
    return data.decode("utf-8", "surrogateescape")


def short_hash(url):
    return hashlib.sha1(_b(url)).hexdigest()[:10]


def url_basename(url):
    path = urllib.parse.urlparse(url).path
    return os.path.basename(urllib.parse.unquote(path)) or "asset"


def sanitize_filepath(text):
    """Mirrors sanitize_filepath in lib/common.sh (run in the C locale): '/'
    becomes '-', CRs go, Windows-reserved characters and every byte outside
    printable ASCII become '_'. Newlines are kept, as tr keeps them."""
    out = bytearray()
    for byte in _b(text):
        if byte == 0x2F:
            out.append(0x2D)
        elif byte == 0x0D:
            continue
        elif byte in b'<>:"\\|?*':
            out.append(0x5F)
        elif byte == 0x0A or 0x20 <= byte <= 0x7E:
            out.append(byte)
        else:
            out.append(0x5F)
    return _s(bytes(out))


def truncate_filename(prefix, name):
    """Cuts name so that prefix+name fits in 255 bytes, keeping the extension
    where possible."""
    budget = max(MAX_NAME_BYTES - len(_b(prefix)), 1)
    name_b = _b(name)
    if len(name_b) <= budget:
        return name
    stem, ext = os.path.splitext(name)
    ext_b = _b(ext)[:32]
    stem_budget = budget - len(ext_b)
    if stem_budget < 1:
        return _s(name_b[:budget])
    return _s(_b(stem)[:stem_budget] + ext_b)


def post_local_filename(post_id, kind, url, filename_hint=""):
    # The shell version passes each step through $(...), which drops
    # trailing newlines; the rstrip calls keep the names identical.
    filename_hint = filename_hint or url_basename(url).rstrip("\n")
    safe = sanitize_filepath(filename_hint).rstrip("\n") or "asset"
    prefix = "%s-%s-%s-" % (post_id, kind, short_hash(url))
    return prefix + truncate_filename(prefix, safe)


def _sanitize_segment(segment):
    segment = segment.replace("\r", "").replace("/", "-")
    return re.sub(r'[<>:"\\|?*]', "_", segment)


def assets_relpath(url):
    parsed = urllib.parse.urlparse(url)
    parts = [urllib.parse.unquote(p) for p in parsed.path.split("/") if p] or ["asset"]
    prefix = ["assets"]
    if parsed.netloc:
        prefix.append(_sanitize_segment(parsed.netloc))
    dir_parts = [_sanitize_segment(p) for p in parts[:-1] if _sanitize_segment(p)]
    name = _sanitize_segment(parts[-1]) or "asset"
    stem, ext = os.path.splitext(name)
    query = re.sub(r"[^A-Za-z0-9._-]", "_", parsed.query).strip("_")
    if query:
        name = "%s_%s%s" % (stem, query, ext)
    return "/".join(prefix + dir_parts + [name])


def relpath_after_segment(url, root, markers):
    """'<root>/<rest of the path after the first marker segment>', or None."""
    parts = [urllib.parse.unquote(p) for p in urllib.parse.urlparse(url).path.split("/") if p]
    markers_lc = {m.lower() for m in markers}
    idx = next((i for i, p in enumerate(parts) if p.lower() in markers_lc), None)
    if idx is None or idx + 1 >= len(parts):
        return None
    return "/".join([root] + [_sanitize_segment(p) for p in parts[idx + 1:]])


def resolve_url(url, base):
    """Mirrors asset_resolve_url: protocol-relative URLs get https, other
    relative ones are joined onto BASE_URL (minus one trailing slash)."""
    if base.endswith("/"):
        base = base[:-1]
    if url.startswith(("https://", "http://")):
        return url
    if url.startswith("//"):
        return "https:" + url
    if url.startswith("/"):
        return base + url
    return base + "/" + url


def looks_like_image(data):
    text = data[:4096].decode("utf-8", "ignore").lstrip("﻿\r\n\t ").lower()
    return (
        data.startswith(b"\x89PNG\r\n\x1a\n")
        or data.startswith(b"\xff\xd8\xff")
        or data.startswith((b"GIF87a", b"GIF89a"))
        or (len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP")
        or data.startswith(b"BM")
        or data.startswith(b"\x00\x00\x01\x00")
        or data.startswith((b"II*\x00", b"MM\x00*"))
        or "<svg" in text[:512]
    )


IMAGE_EXTENSIONS = (".png", ".jpg", ".jpeg", ".gif", ".bmp", ".webp", ".ico", ".tif", ".tiff", ".svg")


def looks_like_html(data):
    text = data[:512].decode("utf-8", "ignore").lstrip("﻿\r\n\t ").lower()
    return text.startswith(("<!doctype html", "<html"))


def _main(argv):
    if not argv:
        print(__doc__, file=sys.stderr)
        return 2
    command, args = argv[0], argv[1:]
    if command == "post-local-filename" and len(args) in (3, 4):
        print(post_local_filename(*args))
    elif command == "assets-relpath" and len(args) == 1:
        print(assets_relpath(args[0]))
    elif command == "relpath-after-segment" and len(args) >= 3:
        result = relpath_after_segment(args[0], args[1], args[2:])
        if result is None:
            return 1
        print(result)
    elif command == "url-basename" and len(args) == 1:
        print(url_basename(args[0]))
    elif command == "short-hash" and len(args) == 1:
        print(short_hash(args[0]))
    elif command == "truncate-filename" and len(args) == 2:
        sys.stdout.write(truncate_filename(*args))
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="surrogateescape")
    sys.exit(_main(sys.argv[1:]))
