from __future__ import annotations

import hashlib
import json
import mimetypes
import os
import posixpath
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, quote, unquote, urlparse

from app.indexer import AuthorEntry, ImageEntry, VolumeEntry, scan_library

try:
    from PIL import Image, ImageOps

    HAS_PIL = True
except ImportError:
    HAS_PIL = False

STATIC_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "static")
THUMB_SEMAPHORE = threading.BoundedSemaphore(4)


class GalleryState:
    def __init__(self, library_dir: str, cache_dir: str) -> None:
        self.library_dir = library_dir
        self.cache_dir = cache_dir
        self.thumb_dir = os.path.join(cache_dir, "thumbs")
        self.progress_path = os.path.join(cache_dir, "progress.json")
        self.covers_path = os.path.join(cache_dir, "author_covers.json")
        self.index_path = os.path.join(cache_dir, "index.json")
        os.makedirs(self.thumb_dir, exist_ok=True)
        self._lock = threading.RLock()
        self._progress_lock = threading.Lock()
        self.authors: list[AuthorEntry] = []
        self.author_map: dict[str, AuthorEntry] = {}
        self.volume_map: dict[str, tuple[AuthorEntry, int]] = {}
        self.image_map: dict[str, ImageEntry] = {}
        self.last_scan_ts: float = 0.0
        self.scan_duration_ms: int = 0
        self.progress: dict[str, Any] = self._load_json_dict(self.progress_path)
        self.custom_covers: dict[str, str] = self._load_json_dict(self.covers_path)
        self.load_cached_index()

    def load_cached_index(self) -> bool:
        """Load previously scanned index from cache without touching LIBRARY_DIR."""
        if not os.path.isfile(self.index_path):
            return False
        try:
            with open(self.index_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            authors: list[AuthorEntry] = []
            author_map: dict[str, AuthorEntry] = {}
            volume_map: dict[str, tuple[AuthorEntry, int]] = {}
            image_map: dict[str, ImageEntry] = {}
            for a_raw in data.get("authors", []):
                vols: list[VolumeEntry] = []
                for v_raw in a_raw.get("volumes", []):
                    imgs = [
                        ImageEntry(
                            id=i["id"],
                            name=i["name"],
                            rel_path=i["rel_path"],
                            date_label=i.get("date_label"),
                            size=int(i.get("size", 0)),
                            mtime_ns=int(i.get("mtime_ns", 0)),
                            is_gif=bool(i.get("is_gif", False)),
                        )
                        for i in v_raw.get("images", [])
                    ]
                    for img in imgs:
                        image_map[img.id] = img
                    vols.append(
                        VolumeEntry(
                            id=v_raw["id"],
                            name=v_raw["name"],
                            rel_path=v_raw["rel_path"],
                            images=imgs,
                            cover_id=v_raw.get("cover_id"),
                            latest_date=v_raw.get("latest_date"),
                            earliest_date=v_raw.get("earliest_date"),
                        )
                    )
                a = AuthorEntry(
                    id=a_raw["id"],
                    name=a_raw["name"],
                    rel_path=a_raw["rel_path"],
                    volumes=vols,
                    cover_id=a_raw.get("cover_id"),
                    latest_date=a_raw.get("latest_date"),
                    image_count=int(a_raw.get("image_count", sum(len(v.images) for v in vols))),
                )
                custom_cid = self.custom_covers.get(a.id)
                if custom_cid and custom_cid in image_map:
                    a.cover_id = custom_cid
                authors.append(a)
                author_map[a.id] = a
                for idx, v in enumerate(vols):
                    volume_map[v.id] = (a, idx)
            with self._lock:
                self.authors = authors
                self.author_map = author_map
                self.volume_map = volume_map
                self.image_map = image_map
                self.last_scan_ts = float(data.get("last_scan_ts", 0.0))
                self.scan_duration_ms = int(data.get("scan_duration_ms", 0))
            return True
        except Exception:
            return False

    def _save_cached_index(self) -> None:
        with self._lock:
            payload = {
                "last_scan_ts": self.last_scan_ts,
                "scan_duration_ms": self.scan_duration_ms,
                "authors": [
                    {
                        "id": a.id,
                        "name": a.name,
                        "rel_path": a.rel_path,
                        "cover_id": a.cover_id,
                        "latest_date": a.latest_date,
                        "image_count": a.image_count,
                        "volumes": [
                            {
                                "id": v.id,
                                "name": v.name,
                                "rel_path": v.rel_path,
                                "cover_id": v.cover_id,
                                "latest_date": v.latest_date,
                                "earliest_date": v.earliest_date,
                                "images": [
                                    {
                                        "id": i.id,
                                        "name": i.name,
                                        "rel_path": i.rel_path,
                                        "date_label": i.date_label,
                                        "size": i.size,
                                        "mtime_ns": i.mtime_ns,
                                        "is_gif": i.is_gif,
                                    }
                                    for i in v.images
                                ],
                            }
                            for v in a.volumes
                        ],
                    }
                    for a in self.authors
                ],
            }
        self._save_json_dict(self.index_path, payload)

    def _load_json_dict(self, path: str) -> dict[str, Any]:
        if not os.path.isfile(path):
            return {}
        try:
            with open(path, "r", encoding="utf-8") as f:
                data = json.load(f)
            return data if isinstance(data, dict) else {}
        except Exception:
            return {}

    def _save_json_dict(self, path: str, data: dict[str, Any]) -> None:
        tmp_path = path + ".tmp"
        with open(tmp_path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        os.replace(tmp_path, path)

    def save_progress(self, author_id: str, volume_id: str, image_index: int) -> dict[str, Any]:
        with self._progress_lock:
            self.progress[author_id] = {
                "volumeId": volume_id,
                "imageIndex": max(0, int(image_index)),
                "updatedAt": int(time.time()),
            }
            self._save_json_dict(self.progress_path, self.progress)
            return self.progress[author_id]

    def set_author_cover(self, author_id: str, image_id: str) -> bool:
        with self._lock:
            author = self.author_map.get(author_id)
            if not author or image_id not in self.image_map:
                return False
            author.cover_id = image_id
        with self._progress_lock:
            self.custom_covers[author_id] = image_id
            self._save_json_dict(self.covers_path, self.custom_covers)
        return True

    def delete_image(self, image_id: str) -> dict[str, Any] | None:
        with self._lock:
            img = self.image_map.get(image_id)
            if not img:
                return None
            lib_real = os.path.realpath(self.library_dir)
            abs_path = os.path.realpath(os.path.join(self.library_dir, *img.rel_path.split("/")))
            if not abs_path.startswith(lib_real + os.sep):
                raise PermissionError("Invalid image path")
            if os.path.isfile(abs_path):
                os.remove(abs_path)

            # Remove cached thumbnail if present
            key = hashlib.sha1(f"{img.id}:{img.mtime_ns}:480".encode()).hexdigest()
            thumb_path = os.path.join(self.thumb_dir, key[:2], f"{key}.webp")
            if os.path.isfile(thumb_path):
                try:
                    os.remove(thumb_path)
                except OSError:
                    pass

            del self.image_map[image_id]

            # Update in-memory author/volume lists
            for a in self.authors:
                for v in a.volumes:
                    before = len(v.images)
                    v.images = [item for item in v.images if item.id != image_id]
                    if len(v.images) != before:
                        a.image_count = sum(len(vol.images) for vol in a.volumes)
                        if v.cover_id == image_id:
                            v.cover_id = v.images[0].id if v.images else None
                        dated = [i.date_label for i in v.images if i.date_label]
                        v.latest_date = dated[0] if dated else None
                        v.earliest_date = dated[-1] if dated else None
                        if a.cover_id == image_id:
                            fallback = next((vol.cover_id for vol in a.volumes if vol.cover_id), None)
                            a.cover_id = fallback
                        self._save_cached_index()
                        return {"deleted": image_id, "volumeId": v.id, "remaining": len(v.images)}
            return {"deleted": image_id}

    def rescan(self) -> dict[str, Any]:
        t0 = time.monotonic()
        authors, image_map = scan_library(self.library_dir)
        author_map: dict[str, AuthorEntry] = {}
        volume_map: dict[str, tuple[AuthorEntry, int]] = {}
        for a in authors:
            author_map[a.id] = a
            custom_cid = self.custom_covers.get(a.id)
            if custom_cid and custom_cid in image_map:
                a.cover_id = custom_cid
            for idx, v in enumerate(a.volumes):
                volume_map[v.id] = (a, idx)
        dt = int((time.monotonic() - t0) * 1000)
        with self._lock:
            self.authors = authors
            self.author_map = author_map
            self.volume_map = volume_map
            self.image_map = image_map
            self.last_scan_ts = time.time()
            self.scan_duration_ms = dt
        self._save_cached_index()
        return {
            "authors": len(authors),
            "images": len(image_map),
            "durationMs": dt,
        }

    def get_authors_payload(self) -> dict[str, Any]:
        with self._lock:
            return {
                "authors": [
                    {
                        "id": a.id,
                        "name": a.name,
                        "coverId": a.cover_id,
                        "latestDate": a.latest_date,
                        "volumeCount": len(a.volumes),
                        "imageCount": a.image_count,
                    }
                    for a in self.authors
                ],
                "totalAuthors": len(self.authors),
                "totalImages": len(self.image_map),
                "lastScanTs": self.last_scan_ts,
                "scanDurationMs": self.scan_duration_ms,
                "progress": self.progress,
            }

    def get_author_payload(self, author_id: str) -> dict[str, Any] | None:
        with self._lock:
            a = self.author_map.get(author_id)
            if not a:
                return None
            return {
                "author": {
                    "id": a.id,
                    "name": a.name,
                    "coverId": a.cover_id,
                    "latestDate": a.latest_date,
                    "volumeCount": len(a.volumes),
                    "imageCount": a.image_count,
                },
                "volumes": [
                    {
                        "id": v.id,
                        "name": v.name,
                        "coverId": v.cover_id,
                        "imageCount": len(v.images),
                        "latestDate": v.latest_date,
                        "earliestDate": v.earliest_date,
                    }
                    for v in a.volumes
                ],
                "progress": self.progress.get(author_id),
            }

    def get_volume_payload(self, volume_id: str) -> dict[str, Any] | None:
        with self._lock:
            item = self.volume_map.get(volume_id)
            if not item:
                return None
            a, idx = item
            v = a.volumes[idx]
            prev_v = a.volumes[idx - 1] if idx > 0 else None
            next_v = a.volumes[idx + 1] if idx + 1 < len(a.volumes) else None
            return {
                "author": {"id": a.id, "name": a.name},
                "volume": {
                    "id": v.id,
                    "name": v.name,
                    "imageCount": len(v.images),
                    "latestDate": v.latest_date,
                    "earliestDate": v.earliest_date,
                },
                "prevVolume": (
                    {"id": prev_v.id, "name": prev_v.name, "imageCount": len(prev_v.images)}
                    if prev_v
                    else None
                ),
                "nextVolume": (
                    {"id": next_v.id, "name": next_v.name, "imageCount": len(next_v.images)}
                    if next_v
                    else None
                ),
                "allVolumes": [
                    {"id": vol.id, "name": vol.name, "imageCount": len(vol.images)}
                    for vol in a.volumes
                ],
                "images": [
                    {
                        "id": img.id,
                        "name": img.name,
                        "dateLabel": img.date_label,
                        "isGif": img.is_gif,
                        "size": img.size,
                    }
                    for img in v.images
                ],
            }

    def resolve_image_path(self, image_id: str) -> tuple[ImageEntry, str] | None:
        with self._lock:
            img = self.image_map.get(image_id)
            if not img:
                return None
            abs_path = os.path.join(self.library_dir, *img.rel_path.split("/"))
            return img, abs_path

    def get_or_build_thumb(self, img: ImageEntry, abs_path: str, max_width: int = 480) -> tuple[str, str]:
        """Return (file_path, content_type) for a cached WebP/JPEG thumbnail or fallback original."""
        if not HAS_PIL or not os.path.isfile(abs_path):
            mime, _ = mimetypes.guess_type(abs_path)
            return abs_path, mime or "application/octet-stream"

        key = hashlib.sha1(f"{img.id}:{img.mtime_ns}:{max_width}".encode()).hexdigest()
        sub = key[:2]
        out_dir = os.path.join(self.thumb_dir, sub)
        out_path = os.path.join(out_dir, f"{key}.webp")
        if os.path.isfile(out_path):
            return out_path, "image/webp"

        with THUMB_SEMAPHORE:
            if os.path.isfile(out_path):
                return out_path, "image/webp"
            os.makedirs(out_dir, exist_ok=True)
            tmp_path = f"{out_path}.{threading.get_ident()}.tmp"
            try:
                with Image.open(abs_path) as im:
                    im = ImageOps.exif_transpose(im)
                    if im.mode not in ("RGB", "RGBA"):
                        im = im.convert("RGB")
                    if im.width > max_width:
                        ratio = max_width / float(im.width)
                        new_h = max(1, int(im.height * ratio))
                        im = im.resize((max_width, new_h), Image.Resampling.LANCZOS)
                    im.save(tmp_path, format="WEBP", quality=82, method=4)
                os.replace(tmp_path, out_path)
                return out_path, "image/webp"
            except Exception:
                if os.path.exists(tmp_path):
                    try:
                        os.remove(tmp_path)
                    except OSError:
                        pass
                mime, _ = mimetypes.guess_type(abs_path)
                return abs_path, mime or "application/octet-stream"


def make_handler(state: GalleryState):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:
            return

        def _send_json(self, payload: Any, status: int = 200) -> None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def _send_file(
            self,
            file_path: str,
            content_type: str,
            cache_control: str,
            download_name: str | None = None,
        ) -> None:
            if not os.path.isfile(file_path):
                self.send_error(HTTPStatus.NOT_FOUND)
                return
            st = os.stat(file_path)
            etag = f'"{st.st_mtime_ns:x}-{st.st_size:x}"'
            if not download_name and self.headers.get("If-None-Match") == etag:
                self.send_response(HTTPStatus.NOT_MODIFIED)
                self.send_header("ETag", etag)
                self.send_header("Cache-Control", cache_control)
                self.end_headers()
                return

            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(st.st_size))
            self.send_header("ETag", etag)
            self.send_header("Cache-Control", cache_control)
            if download_name:
                encoded = quote(download_name)
                self.send_header(
                    "Content-Disposition",
                    f"attachment; filename=\"{encoded}\"; filename*=UTF-8''{encoded}",
                )
            self.end_headers()
            if self.command != "HEAD":
                with open(file_path, "rb") as f:
                    while True:
                        chunk = f.read(65536)
                        if not chunk:
                            break
                        self.wfile.write(chunk)

        def do_HEAD(self) -> None:
            self.do_GET()

        def do_GET(self) -> None:
            parsed = urlparse(self.path)
            path = unquote(parsed.path)

            if path == "/api/health":
                self._send_json({"ok": True, "pil": HAS_PIL, "authors": len(state.authors), "images": len(state.image_map)})
                return
            if path == "/api/manifest":
                self._send_json({
                    "name": os.environ.get("GALLERY_NAME", "本地画廊"),
                    "protocol": "local-gallery-v1",
                    "authors": len(state.authors),
                    "images": len(state.image_map),
                })
                return
            if path == "/api/authors":
                self._send_json(state.get_authors_payload())
                return
            if path.startswith("/api/authors/"):
                aid = path[len("/api/authors/") :].strip("/")
                data = state.get_author_payload(aid)
                if data is None:
                    self._send_json({"error": "Author not found"}, status=404)
                else:
                    self._send_json(data)
                return
            if path.startswith("/api/volumes/"):
                vid = path[len("/api/volumes/") :].strip("/")
                data = state.get_volume_payload(vid)
                if data is None:
                    self._send_json({"error": "Volume not found"}, status=404)
                else:
                    self._send_json(data)
                return
            if path.startswith("/thumb/"):
                iid = path[len("/thumb/") :].strip("/")
                resolved = state.resolve_image_path(iid)
                if not resolved:
                    self.send_error(HTTPStatus.NOT_FOUND)
                    return
                img, abs_path = resolved
                thumb_path, ctype = state.get_or_build_thumb(img, abs_path, max_width=480)
                self._send_file(thumb_path, ctype, "public, max-age=2592000, immutable")
                return
            if path.startswith("/image/"):
                iid = path[len("/image/") :].strip("/")
                resolved = state.resolve_image_path(iid)
                if not resolved:
                    self.send_error(HTTPStatus.NOT_FOUND)
                    return
                img_entry, abs_path = resolved
                mime, _ = mimetypes.guess_type(abs_path)
                qs = parse_qs(parsed.query)
                dl_name = img_entry.name if qs.get("download") == ["1"] else None
                self._send_file(abs_path, mime or "application/octet-stream", "public, max-age=86400", download_name=dl_name)
                return

            # Static files & SPA fallback
            rel = posixpath.normpath(path.lstrip("/"))
            if rel in ("", ".") or rel.startswith(".."):
                rel = "index.html"
            candidate = os.path.join(STATIC_DIR, *rel.split("/"))
            if not os.path.isfile(candidate):
                candidate = os.path.join(STATIC_DIR, "index.html")
            mime, _ = mimetypes.guess_type(candidate)
            self._send_file(candidate, mime or "text/html; charset=utf-8", "no-cache")

        def _read_json_body(self) -> dict[str, Any] | None:
            length = int(self.headers.get("Content-Length") or "0")
            raw = self.rfile.read(min(length, 65536)) if length > 0 else b"{}"
            try:
                data = json.loads(raw.decode("utf-8"))
                return data if isinstance(data, dict) else None
            except Exception:
                return None

        def do_DELETE(self) -> None:
            parsed = urlparse(self.path)
            path = unquote(parsed.path)
            if path.startswith("/api/images/"):
                iid = path[len("/api/images/") :].strip("/")
                try:
                    res = state.delete_image(iid)
                except PermissionError:
                    self._send_json({"error": "Forbidden"}, status=403)
                    return
                if not res:
                    self._send_json({"error": "Image not found"}, status=404)
                else:
                    self._send_json({"ok": True, **res})
                return
            self._send_json({"error": "Not found"}, status=404)

        def do_POST(self) -> None:
            parsed = urlparse(self.path)
            path = unquote(parsed.path)
            if path == "/api/rescan":
                summary = state.rescan()
                self._send_json({"ok": True, **summary})
                return
            if path.startswith("/api/authors/") and path.endswith("/cover"):
                aid = path[len("/api/authors/") : -len("/cover")].strip("/")
                body = self._read_json_body()
                if not body or not body.get("imageId"):
                    self._send_json({"error": "Missing imageId"}, status=400)
                    return
                if not state.set_author_cover(aid, str(body["imageId"])):
                    self._send_json({"error": "Author or image not found"}, status=404)
                    return
                self._send_json({"ok": True, "authorId": aid, "coverId": str(body["imageId"])})
                return
            if path.startswith("/api/images/") and path.endswith("/delete"):
                iid = path[len("/api/images/") : -len("/delete")].strip("/")
                try:
                    res = state.delete_image(iid)
                except PermissionError:
                    self._send_json({"error": "Forbidden"}, status=403)
                    return
                if not res:
                    self._send_json({"error": "Image not found"}, status=404)
                else:
                    self._send_json({"ok": True, **res})
                return
            if path == "/api/images/batch-delete":
                body = self._read_json_body()
                ids = body.get("ids") if body else None
                if not isinstance(ids, list) or not ids:
                    self._send_json({"error": "Missing ids list"}, status=400)
                    return
                deleted: list[str] = []
                for iid in ids:
                    try:
                        if state.delete_image(str(iid)):
                            deleted.append(str(iid))
                    except PermissionError:
                        pass
                self._send_json({"ok": True, "deleted": deleted, "count": len(deleted)})
                return
            if path == "/api/progress":
                body = self._read_json_body()
                if body is None:
                    self._send_json({"error": "Invalid JSON"}, status=400)
                    return
                author_id = str(body.get("authorId") or "")
                volume_id = str(body.get("volumeId") or "")
                image_index = int(body.get("imageIndex") or 0)
                if not author_id or not volume_id:
                    self._send_json({"error": "Missing authorId or volumeId"}, status=400)
                    return
                saved = state.save_progress(author_id, volume_id, image_index)
                self._send_json({"ok": True, "progress": saved})
                return
            self._send_json({"error": "Not found"}, status=404)

    return Handler


def main() -> None:
    library_dir = os.environ.get("LIBRARY_DIR", "/library")
    cache_dir = os.environ.get("CACHE_DIR", "/cache")
    port = int(os.environ.get("PORT", "5010"))
    state = GalleryState(library_dir, cache_dir)
    print(f"[LocalGallery] Loaded cached index: {len(state.authors)} authors, {len(state.image_map)} images (PIL={HAS_PIL})")
    server = ThreadingHTTPServer(("0.0.0.0", port), make_handler(state))
    print(f"[LocalGallery] Listening on http://0.0.0.0:{port}")
    server.serve_forever()


if __name__ == "__main__":
    main()
