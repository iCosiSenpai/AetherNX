# The launcher's Stick dead zone (DM_PAD_DEADZONE) must be applied when the pad input starts, in both front ends that read it.
# A statement written after a // comment on the same line is not code: it was lost there, so the saved dead zone did nothing after a relaunch.
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
FRONTS = ["dm/host/front_mac.m", "dm/ios/Sources/DmGamepad.m"]
STATEMENT = "g_pad_deadzone = pad_deadzone_value(deadzone ? strtof(deadzone, NULL) : 0);"


class PadDeadzoneStartTests(unittest.TestCase):
    def test_start_sets_the_deadzone_as_code(self):
        for rel in FRONTS:
            with self.subTest(file=rel):
                lines = (ROOT / rel).read_text(encoding="utf-8").splitlines()
                code = [line.split("//")[0] for line in lines if STATEMENT in line]
                self.assertTrue(any(STATEMENT in c for c in code), f"{rel}: the DM_PAD_DEADZONE assignment is not code")


if __name__ == "__main__":
    unittest.main()
