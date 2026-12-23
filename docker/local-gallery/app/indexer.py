from __future__ import annotations

import hashlib
import os
import re
from dataclasses import dataclass, field
from typing import Iterable

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif", ".bmp"}

# Matches leading YYYY.MM.DD, YYYY-MM-DD, YYYY_MM_DD, or YYYYMMDD
DATE_PREFIX_RE = re.compile(
    r"^\s*(\d{4})[.\-_]?(\d{2})[.\-_]?(\d{2})(?:\b|(?=[_\-\s\u4e00-\u9fff]))"
)
NATURAL_SPLIT_RE = re.compile(r"(\d+)")
YEAR_RE = re.compile(r"^\s*(\d{4})\b")


def is_image_file(filename: str) -> bool:
    if filename.startswith("."):
        return False
    _, ext = os.path.splitext(filename)
    return ext.lower() in IMAGE_EXTS


def natural_key(text: str) -> tuple:
    parts = NATURAL_SPLIT_RE.split(text.lower())
    out = []
    for p in parts:
        if not p:
            continue
        if p.isdigit():
            out.append((0, int(p), ""))
        else:
            out.append((1, 0, p))
    return tuple(out)


def parse_image_sort_key(filename: str, mtime_ns: int = 0) -> tuple:
    """Sort key placing newest YYYY.MM.DD first, while keeping same-date pages in natural ascending order."""
    stem, _ = os.path.splitext(filename)
    m = DATE_PREFIX_RE.match(stem)
    if m:
        year, month, day = int(m.group(1)), int(m.group(2)), int(m.group(3))
        if 1900 <= year <= 2100 and 1 <= month <= 12 and 1 <= day <= 31:
            rest = stem[m.end() :].lstrip("_- .")
            # Separate trailing page/index suffix if present so different artworks on the same date group cleanly
            return (0, -year, -month, -day, natural_key(rest), natural_key(filename))
    return (1, -mtime_ns, 0, 0, natural_key(stem), natural_key(filename))


def extract_date_label(filename: str) -> str | None:
    stem, _ = os.path.splitext(filename)
    m = DATE_PREFIX_RE.match(stem)
    if not m:
        return None
    year, month, day = int(m.group(1)), int(m.group(2)), int(m.group(3))
    if 1900 <= year <= 2100 and 1 <= month <= 12 and 1 <= day <= 31:
        return f"{year:04d}.{month:02d}.{day:02d}"
    return None


def parse_volume_sort_key(volume_name: str) -> tuple:
    """Sort newest year volumes first (e.g. 2026 -> 2025 -> 2024), non-year folders after."""
    m = YEAR_RE.match(volume_name)
    if m:
        return (0, -int(m.group(1)), natural_key(volume_name))
    return (1, 0, natural_key(volume_name))


def make_id(rel_path: str) -> str:
    return hashlib.sha1(rel_path.encode("utf-8", errors="surrogateescape")).hexdigest()[:16]


@dataclass
class ImageEntry:
    id: str
    name: str
    rel_path: str
    date_label: str | None
    size: int
    mtime_ns: int
    is_gif: bool


@dataclass
class VolumeEntry:
    id: str
    name: str
    rel_path: str
    images: list[ImageEntry] = field(default_factory=list)
    cover_id: str | None = None
    latest_date: str | None = None
    earliest_date: str | None = None


@dataclass
class AuthorEntry:
    id: str
    name: str
    rel_path: str
    volumes: list[VolumeEntry] = field(default_factory=list)
    cover_id: str | None = None
    latest_date: str | None = None
    image_count: int = 0


def _scan_dir_images(dir_abs: str, rel_prefix: str) -> list[ImageEntry]:
    raw: list[tuple[tuple, ImageEntry]] = []
    try:
        with os.scandir(dir_abs) as it:
            for entry in it:
                if not entry.is_file(follow_symlinks=True):
                    continue
                if not is_image_file(entry.name):
                    continue
                try:
                    st = entry.stat(follow_symlinks=True)
                except OSError:
                    continue
                rel_path = f"{rel_prefix}/{entry.name}" if rel_prefix else entry.name
                img = ImageEntry(
                    id=make_id(rel_path),
                    name=entry.name,
                    rel_path=rel_path,
                    date_label=extract_date_label(entry.name),
                    size=st.st_size,
                    mtime_ns=st.st_mtime_ns,
                    is_gif=entry.name.lower().endswith(".gif"),
                )
                raw.append((parse_image_sort_key(entry.name, st.st_mtime_ns), img))
    except OSError:
        return []

    raw.sort(key=lambda item: item[0])
    return [item[1] for item in raw]


def _scan_nested_images(dir_abs: str, rel_prefix: str) -> list[ImageEntry]:
    """Recursively collect images inside a volume directory if nested subfolders exist."""
    collected: list[tuple[tuple, ImageEntry]] = []
    for root, dirs, files in os.walk(dir_abs, followlinks=True):
        dirs[:] = sorted([d for d in dirs if not d.startswith(".")])
        sub_rel = os.path.relpath(root, dir_abs)
        for fn in files:
            if not is_image_file(fn):
                continue
            abs_p = os.path.join(root, fn)
            try:
                st = os.stat(abs_p)
            except OSError:
                continue
            rel_path = (
                f"{rel_prefix}/{fn}"
                if sub_rel == "."
                else f"{rel_prefix}/{sub_rel.replace(os.sep, '/')}/{fn}"
            )
            img = ImageEntry(
                id=make_id(rel_path),
                name=fn,
                rel_path=rel_path,
                date_label=extract_date_label(fn),
                size=st.st_size,
                mtime_ns=st.st_mtime_ns,
                is_gif=fn.lower().endswith(".gif"),
            )
            collected.append((parse_image_sort_key(fn, st.st_mtime_ns), img))
    collected.sort(key=lambda item: item[0])
    return [item[1] for item in collected]


def scan_library(library_root: str) -> tuple[list[AuthorEntry], dict[str, ImageEntry]]:
    authors: list[AuthorEntry] = []
    image_map: dict[str, ImageEntry] = {}

    if not os.path.isdir(library_root):
        return authors, image_map

    try:
        top_entries = [e for e in os.scandir(library_root) if e.is_dir(follow_symlinks=True) and not e.name.startswith(".")]
    except OSError:
        return authors, image_map

    for author_dir in top_entries:
        author_name = author_dir.name
        author_rel = author_name
        volumes: list[VolumeEntry] = []
        root_cover_id: str | None = None

        try:
            sub_entries = list(os.scandir(author_dir.path))
        except OSError:
            continue

        loose_images = []
        sub_dirs = []
        for sub in sub_entries:
            if sub.name.startswith("."):
                continue
            if sub.is_dir(follow_symlinks=True):
                sub_dirs.append(sub)
            elif sub.is_file(follow_symlinks=True) and is_image_file(sub.name):
                loose_images.append(sub)
                if sub.name.lower().startswith("cover."):
                    rel_p = f"{author_rel}/{sub.name}"
                    try:
                        st = sub.stat(follow_symlinks=True)
                        img = ImageEntry(
                            id=make_id(rel_p),
                            name=sub.name,
                            rel_path=rel_p,
                            date_label=extract_date_label(sub.name),
                            size=st.st_size,
                            mtime_ns=st.st_mtime_ns,
                            is_gif=sub.name.lower().endswith(".gif"),
                        )
                        image_map[img.id] = img
                        root_cover_id = img.id
                    except OSError:
                        pass

        sub_dirs.sort(key=lambda d: parse_volume_sort_key(d.name))

        for vol_dir in sub_dirs:
            vol_rel = f"{author_rel}/{vol_dir.name}"
            imgs = _scan_nested_images(vol_dir.path, vol_rel)
            if not imgs:
                continue
            for img in imgs:
                image_map[img.id] = img
            dated = [i.date_label for i in imgs if i.date_label]
            vol = VolumeEntry(
                id=make_id(vol_rel),
                name=vol_dir.name,
                rel_path=vol_rel,
                images=imgs,
                cover_id=imgs[0].id,
                latest_date=dated[0] if dated else None,
                earliest_date=dated[-1] if dated else None,
            )
            volumes.append(vol)

        if loose_images:
            imgs = _scan_dir_images(author_dir.path, author_rel)
            if imgs:
                for img in imgs:
                    image_map[img.id] = img
                dated = [i.date_label for i in imgs if i.date_label]
                volumes.append(
                    VolumeEntry(
                        id=make_id(f"{author_rel}/__loose__"),
                        name="未分卷",
                        rel_path=author_rel,
                        images=imgs,
                        cover_id=imgs[0].id,
                        latest_date=dated[0] if dated else None,
                        earliest_date=dated[-1] if dated else None,
                    )
                )

        if not volumes:
            continue

        total_count = sum(len(v.images) for v in volumes)
        latest_dates = [v.latest_date for v in volumes if v.latest_date]
        author_latest = max(latest_dates) if latest_dates else None
        author_cover = root_cover_id or volumes[0].cover_id
        authors.append(
            AuthorEntry(
                id=make_id(author_rel),
                name=author_name,
                rel_path=author_rel,
                volumes=volumes,
                cover_id=author_cover,
                latest_date=author_latest,
                image_count=total_count,
            )
        )

    authors.sort(key=lambda a: (0 if a.latest_date else 1, "" if not a.latest_date else _invert_date(a.latest_date), natural_key(a.name)))
    return authors, image_map


def _invert_date(date_str: str) -> str:
    # Convert '2026.12.22' into descending-sortable string
    digits = "".join(ch for ch in date_str if ch.isdigit())
    return "".join(str(9 - int(d)) for d in digits)
