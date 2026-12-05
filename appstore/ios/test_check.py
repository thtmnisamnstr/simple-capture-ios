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


class Claims(unittest.TestCase):
    def test_screen_recording_is_allowed(self):
        for t in (
            "Record your screen with your camera.",
            "Record the entire screen or just a selection, with the sound of your apps.",
            "A screen recorder and editor.",
            "Screen Recorder & Editor",
            "The takes are added to the Mac's recording in sync.",
            "It uses a broadcast upload extension.",
            "There is no account, sign-in or server.",
        ):
            with self.subTest(t=t):
                self.assertEqual(check.untrue_claims(t), [], t)
                self.assertEqual(check.check_text("description.txt", t), [], t)

    def test_untrue_claims_are_caught(self):
        for t in (
            "Record a single app.",
            "simple-capture records one window at a time.",
            "Capture windows and apps.",
            "Projects sync with iCloud.",
            "Your videos are backed up to the cloud.",
            "Upload straight to your channel.",
            "Live stream your screen.",
            "Sign in to see your projects everywhere.",
            "The best screen recorder.",
            "Seamless editing with AI.",
            "The #1 video editor.",
        ):
            with self.subTest(t=t):
                self.assertTrue(check.untrue_claims(t), t)
                self.assertTrue(check.check_text("description.txt", t), t)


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
        self.assertTrue(check.keyword_problems("iphone,gif"))
        self.assertTrue(check.keyword_problems("gif,airdrop"))
        self.assertEqual(check.keyword_problems("screen recording,webcam"), [])

    def test_the_listing_in_this_repo_passes(self):
        for loc in sorted((check.ROOT / "metadata").iterdir()):
            problems, counts = check.check_locale(loc)
            self.assertEqual(problems, [])
            self.assertLessEqual(counts[f"{loc.name}/keywords.txt"], 100)


class SharedFields(unittest.TestCase):
    def test_the_desktop_subtitle_is_accepted(self):
        self.assertEqual(check.check_text("subtitle.txt", "Screen Recorder & Editor"), [])

    def test_the_pinned_shared_fields_pass(self):
        self.assertEqual(check.shared_subtitle_problems(), [])

    def test_a_subtitle_the_phone_cannot_keep_fails(self):
        self.assertTrue(check.check_text("subtitle.txt", "Record Any App on Windows"))
        self.assertTrue(check.check_text("subtitle.txt", "The Best Free Recorder"))


if __name__ == "__main__":
    unittest.main()
