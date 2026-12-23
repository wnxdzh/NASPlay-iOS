import os
import tempfile
import unittest

from app.indexer import parse_image_sort_key, parse_volume_sort_key, scan_library


class IndexerTests(unittest.TestCase):
    def test_newest_date_first_and_natural_pages(self):
        names = [
            "2024.01.08_Ping Yi_10.jpg",
            "2024.01.08_Ping Yi_2.jpg",
            "2024.01.08_Ping Yi_0.jpg",
            "2024.01.08_Ping Yi_1.jpg",
            "2025.03.15_New Art_0-cover.png",
            "2023.12.31_Old Art_0.jpg",
            "undated_bonus.jpg",
        ]
        ordered = sorted(names, key=lambda n: parse_image_sort_key(n, 0))
        self.assertEqual(
            ordered,
            [
                "2025.03.15_New Art_0-cover.png",
                "2024.01.08_Ping Yi_0.jpg",
                "2024.01.08_Ping Yi_1.jpg",
                "2024.01.08_Ping Yi_2.jpg",
                "2024.01.08_Ping Yi_10.jpg",
                "2023.12.31_Old Art_0.jpg",
                "undated_bonus.jpg",
            ],
        )

    def test_volume_sort_newest_year_first(self):
        vols = ["2016", "2026", "2024", "2025", "Bonus"]
        ordered = sorted(vols, key=parse_volume_sort_key)
        self.assertEqual(ordered, ["2026", "2025", "2024", "2016", "Bonus"])

    def test_scan_library_structure_and_ignores_non_images(self):
        with tempfile.TemporaryDirectory() as tmp:
            a1 = os.path.join(tmp, "AuthorA")
            os.makedirs(os.path.join(a1, "2025"))
            os.makedirs(os.path.join(a1, "2026"))
            for p in [
                os.path.join(a1, "2025", "2025.05.01_old.jpg"),
                os.path.join(a1, "2026", "2026.12.22_new.png"),
                os.path.join(a1, "2026", "2026.12.20_mid.jpg"),
                os.path.join(a1, "更新.txt"),
            ]:
                with open(p, "wb") as f:
                    f.write(b"fake")

            authors, image_map = scan_library(tmp)
            self.assertEqual(len(authors), 1)
            author = authors[0]
            self.assertEqual(author.name, "AuthorA")
            self.assertEqual(author.image_count, 3)
            self.assertEqual(author.latest_date, "2026.12.22")
            self.assertEqual([v.name for v in author.volumes], ["2026", "2025"])
            self.assertEqual(
                [img.name for img in author.volumes[0].images],
                ["2026.12.22_new.png", "2026.12.20_mid.jpg"],
            )
            self.assertEqual(len(image_map), 3)


if __name__ == "__main__":
    unittest.main()
