# python3 -m unittest tool/factory/test_provision.py
import hashlib, json, os, sys, tempfile, unittest
sys.path.insert(0, os.path.dirname(__file__))
import provision as p


class T(unittest.TestCase):
    def test_codes(self):
        i, s, u, c = p.new_device_id(), p.new_secret(), p.new_setup_code(), p.new_claim_code()
        self.assertRegex(i, r"^[0-9a-f]{16}$")
        self.assertEqual(len(s), 43)
        self.assertRegex(u, r"^[0-9]{8}$")
        self.assertRegex(c, r"^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{10}$")
        self.assertEqual(p.pretty_claim("abcdefgh23"), "ABCD-EFGH-23")
        self.assertEqual(p.ap_ssid("0123456789abcdef"), "Molaplan-CDEF")

    def test_sql_has_only_hashes(self):
        sql = p.register_sql("0123456789abcdef", "S" * 43, "abcd-efgh-23", "ilp")
        self.assertNotIn("S" * 43, sql)
        self.assertNotIn("ABCDEFGH23", sql)
        self.assertIn(hashlib.sha256(b"ABCDEFGH23").hexdigest(), sql)
        with self.assertRaises(ValueError):
            p.register_sql("x'; drop", "S" * 43, "ABCDEFGH23", "ilp")

    def test_provision_line(self):
        line = p.provision_line("0123456789abcdef", "S" * 43, "12345678")
        self.assertTrue(line.startswith("MPPROV "))
        self.assertEqual(json.loads(line[7:])["setup"], "12345678")

    def test_provision_line_wired(self):
        line = p.provision_line("0123456789abcdef", "S" * 43, "12345678", "wired", "mhi_spi")
        d = json.loads(line[7:])
        self.assertEqual((d["variant"], d["brand"]), ("wired", "mhi_spi"))
        self.assertNotIn("variant", json.loads(p.provision_line("0123456789abcdef", "S" * 43, "12345678")[7:]))
        with self.assertRaises(ValueError):
            p.provision_line("0123456789abcdef", "S" * 43, "12345678", "wired", "nope")
        with self.assertRaises(ValueError):
            p.provision_line("0123456789abcdef", "S" * 43, "12345678", "usb")
        self.assertIn("Mitsubishi Heavy", p.variant_text("wired", "mhi_spi"))

    def test_board_images_and_labels(self):
        self.assertEqual(p.BOARDS["xiao-c3"][0], "esp32c3")
        self.assertEqual(p.BOARDS["esp32"][0], "esp32")
        p.check_image("dist/molaplan-ilp-xiao-c3-factory.bin", "xiao-c3")
        p.check_image("dist/molaplan-ilp-esp32-factory.bin", "esp32")
        p.check_image("custom.bin", "xiao-c3")  # unknown names are the operator's business
        with self.assertRaises(SystemExit):
            p.check_image("dist/molaplan-ilp-esp32-factory.bin", "xiao-c3")
        with self.assertRaises(SystemExit):
            p.check_image("dist/molaplan-ilp-xiao-c3-factory.bin", "esp32")
        self.assertEqual(p.variant_text("ir", "", "esp32"), p.VARIANTS["ir"])
        self.assertIn("XIAO ESP32-C3", p.variant_text("wired", "midea", "xiao-c3"))

    def test_label(self):
        try:
            import qrcode  # noqa: F401
        except ImportError:
            self.skipTest("qrcode not installed")
        with tempfile.TemporaryDirectory() as d:
            files = p.make_label(__import__("pathlib").Path(d), "0123456789abcdef", "ABCDEFGH23", "12345678", "ilp")
            self.assertTrue(all(f.stat().st_size > 1000 for f in files))


if __name__ == "__main__":
    unittest.main()
