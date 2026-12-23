import json
import os
import tempfile
import threading
import unittest
import urllib.request
from http.server import ThreadingHTTPServer

from app.server import GalleryState, make_handler

# 1x1 valid PNG
TINY_PNG = (
    b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
    b"\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc\xf8\xcf\xc0"
    b"\x00\x00\x03\x01\x01\x00\x18\xdd\x8d\xb0\x00\x00\x00\x00IEND\xaeB`\x82"
)


class ServerIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.lib = os.path.join(self.tmp.name, "library")
        self.cache = os.path.join(self.tmp.name, "cache")
        os.makedirs(os.path.join(self.lib, "ArtistX", "2026"))
        os.makedirs(os.path.join(self.lib, "ArtistX", "2025"))
        for p in [
            os.path.join(self.lib, "ArtistX", "2026", "2026.12.22_latest.png"),
            os.path.join(self.lib, "ArtistX", "2026", "2026.12.01_older.png"),
            os.path.join(self.lib, "ArtistX", "2025", "2025.11.11_prev.png"),
        ]:
            with open(p, "wb") as f:
                f.write(TINY_PNG)

        self.state = GalleryState(self.lib, self.cache)
        self.state.rescan()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(self.state))
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.tmp.cleanup()

    def _get_json(self, path):
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}{path}") as r:
            return r.status, json.loads(r.read().decode("utf-8"))

    def test_end_to_end_authors_volumes_images_and_progress(self):
        st, authors_res = self._get_json("/api/authors")
        self.assertEqual(st, 200)
        self.assertEqual(authors_res["totalAuthors"], 1)
        author = authors_res["authors"][0]
        self.assertEqual(author["name"], "ArtistX")
        self.assertEqual(author["latestDate"], "2026.12.22")

        st, author_res = self._get_json(f"/api/authors/{author['id']}")
        self.assertEqual(st, 200)
        vols = author_res["volumes"]
        self.assertEqual([v["name"] for v in vols], ["2026", "2025"])

        # Volume 2026 should link nextVolume -> 2025
        st, vol2026 = self._get_json(f"/api/volumes/{vols[0]['id']}")
        self.assertEqual(st, 200)
        self.assertIsNone(vol2026["prevVolume"])
        self.assertEqual(vol2026["nextVolume"]["name"], "2025")
        self.assertEqual([i["name"] for i in vol2026["images"]], ["2026.12.22_latest.png", "2026.12.01_older.png"])

        # Volume 2025 should link prevVolume -> 2026
        st, vol2025 = self._get_json(f"/api/volumes/{vols[1]['id']}")
        self.assertEqual(vol2025["prevVolume"]["name"], "2026")
        self.assertIsNone(vol2025["nextVolume"])

        # Fetch thumbnail and original image
        img_id = vol2026["images"][0]["id"]
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/thumb/{img_id}") as r:
            self.assertEqual(r.status, 200)
            self.assertTrue(len(r.read()) > 0)
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/image/{img_id}") as r:
            self.assertEqual(r.status, 200)
            self.assertEqual(r.read(), TINY_PNG)

        # Save progress
        req = urllib.request.Request(
            f"http://127.0.0.1:{self.port}/api/progress",
            data=json.dumps({"authorId": author["id"], "volumeId": vols[0]["id"], "imageIndex": 1}).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req) as r:
            self.assertEqual(r.status, 200)
        _, author_res2 = self._get_json(f"/api/authors/{author['id']}")
        self.assertEqual(author_res2["progress"]["imageIndex"], 1)

        # Download header check
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}/image/{img_id}?download=1") as r:
            self.assertEqual(r.status, 200)
            self.assertIn("attachment;", r.headers.get("Content-Disposition", ""))

        # Set custom author cover to second image
        second_img_id = vol2026["images"][1]["id"]
        req_cover = urllib.request.Request(
            f"http://127.0.0.1:{self.port}/api/authors/{author['id']}/cover",
            data=json.dumps({"imageId": second_img_id}).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req_cover) as r:
            self.assertEqual(r.status, 200)
        _, author_res3 = self._get_json(f"/api/authors/{author['id']}")
        self.assertEqual(author_res3["author"]["coverId"], second_img_id)

        # Delete first image
        req_del = urllib.request.Request(
            f"http://127.0.0.1:{self.port}/api/images/{img_id}/delete",
            method="POST",
        )
        with urllib.request.urlopen(req_del) as r:
            self.assertEqual(r.status, 200)
        _, vol2026_after = self._get_json(f"/api/volumes/{vols[0]['id']}")
        self.assertEqual(len(vol2026_after["images"]), 1)
        self.assertFalse(os.path.exists(os.path.join(self.lib, "ArtistX", "2026", "2026.12.22_latest.png")))

        # Verify cached index reloads without rescanning LIBRARY_DIR
        state2 = GalleryState(self.lib, self.cache)
        self.assertEqual(len(state2.authors), 1)
        self.assertEqual(state2.authors[0].cover_id, second_img_id)
        self.assertEqual(state2.authors[0].image_count, 2)


if __name__ == "__main__":
    unittest.main()
