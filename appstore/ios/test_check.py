"""Run: python3 -I appstore/ios/test_check.py"""

import importlib.util
import sys
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("check", Path(__file__).resolve().parent / "check.py")
check = importlib.util.module_from_spec(spec)
sys.modules["check"] = check
spec.loader.exec_module(check)


class ScreenClaims(unittest.TestCase):
    def test_claims_are_caught(self):
        for t in (
            "Record your screen with your camera.",
            "simple-capture records the iPhone screen.",
            "A screen recorder and editor.",
            "Screen Recorder & Editor",
            "Make a screencast in seconds.",
            "The best screen recording app.",
            "Capture the whole screen.",
            "Recording of the iPad's screen and sound.",
        ):
            with self.subTest(t=t):
                self.assertTrue(check.screen_claims(t), t)

    def test_honest_wording_passes(self):
        for t in (
            "Made a screen recording with the screen recorder built into your iPhone or iPad? Import it.",
            "It edits recordings made with the built-in screen recorder.",
            "It does not record the screen itself.",
            "Import screen recordings from Photos.",
        ):
            with self.subTest(t=t):
                self.assertEqual(check.screen_claims(t), [], t)


class Rules(unittest.TestCase):
    def problems(self, t, name="description.txt"):
        return check.check_text(name, t)

    def test_banned_words(self):
        for t in (
            "Now in beta.",
            "It is free.",
            "Only $4.99.",
            "Works on Android too.",
            "Export WebM and ProRes.",
            "The app makes no network connections.",
            "Works offline.",
            "Write to me at someone@example.com.",
            "**bold**",
            "- a bullet",
        ):
            with self.subTest(t=t):
                self.assertTrue(self.problems(t), t)

    def test_allowed(self):
        for t in ("Needs 500 MB of free space.", "Exports MP4, MOV and GIF.", "It never connects to the internet."):
            with self.subTest(t=t):
                self.assertEqual(self.problems(t), [], t)

    def test_review_notes_may_use_bullets(self):
        self.assertEqual(self.problems("- Camera: when you tap Record.", "review_notes.txt"), [])

    def test_keywords(self):
        self.assertEqual(check.keyword_problems("video editor,trim,gif"), [])
        self.assertTrue(check.keyword_problems("trim, gif"))
        self.assertTrue(check.keyword_problems("trim,,gif"))
        self.assertTrue(check.keyword_problems("gif,GIF"))
        self.assertTrue(check.keyword_problems("simple-capture,gif"))

    def test_the_listing_in_this_repo_passes(self):
        for loc in sorted((check.ROOT / "metadata").iterdir()):
            problems, counts = check.check_locale(loc)
            self.assertEqual(problems, [])
            self.assertLessEqual(counts[f"{loc.name}/keywords.txt"], 100)


if __name__ == "__main__":
    unittest.main()
