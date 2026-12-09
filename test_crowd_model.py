import hashlib
import tempfile
import unittest
from pathlib import Path

from crowd_model import verify_checksum


class ChecksumTests(unittest.TestCase):
    def test_a_changed_weight_file_is_refused_and_unlisted_files_pass(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            weights = d / "model.pth"
            weights.write_bytes(b"original")
            sums = d / "weights.sha256"
            sums.write_text(f"{hashlib.sha256(b'original').hexdigest()}  model.pth\n")
            verify_checksum(weights, sums)                       # matches
            weights.write_bytes(b"tampered")
            with self.assertRaises(RuntimeError):
                verify_checksum(weights, sums)
            other = d / "other.pth"
            other.write_bytes(b"x")
            verify_checksum(other, sums)                         # not listed: not checked
            verify_checksum(weights, d / "missing.sha256")       # no list at all: not checked


if __name__ == "__main__":
    unittest.main()
