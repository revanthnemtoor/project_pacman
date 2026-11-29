"""Isolated pacman & Mach-O verification tests without touching live /opt/pacman DB."""

from __future__ import annotations

import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACMAN = Path("/opt/pacman/bin/pacman")
REPO_ADD = Path("/opt/pacman/bin/repo-add")


@unittest.skipUnless(PACMAN.is_file(), "/opt/pacman/bin/pacman not installed")
class IsolatedPacmanTests(unittest.TestCase):
    def test_isolated_dbpath_repo_roundtrip_with_tempdir(self) -> None:
        base_pkg = next(iter(sorted((ROOT / "core").glob("base-[0-9]*-darwin_x86_64.pkg.tar.zst"))))
        with tempfile.TemporaryDirectory(prefix="pacman_isolated_") as tmp:
            tmp_path = Path(tmp)
            db_dir = tmp_path / "db"
            cache_dir = tmp_path / "cache"
            repo_dir = tmp_path / "repo"
            log_file = tmp_path / "pacman.log"
            conf_file = tmp_path / "pacman.conf"
            db_dir.mkdir()
            cache_dir.mkdir()
            repo_dir.mkdir()

            pkg_copy = repo_dir / base_pkg.name
            shutil.copyfile(base_pkg, pkg_copy)
            shutil.copyfile(base_pkg.with_name(base_pkg.name + ".sig"), repo_dir / (base_pkg.name + ".sig"))

            if REPO_ADD.is_file():
                subprocess.run(
                    [str(REPO_ADD), "-q", str(repo_dir / "testrepo.db.tar.gz"), str(pkg_copy)],
                    check=True,
                )

            conf_lines = [
                "[options]",
                f"RootDir = {tmp_path}/root",
                f"DBPath = {db_dir}",
                f"CacheDir = {cache_dir}",
                f"LogFile = {log_file}",
                "Architecture = auto any",
            ]
            if Path("/opt/pacman/etc/pacman.d/gnupg/pubring.gpg").is_file():
                conf_lines += [
                    "GPGDir = /opt/pacman/etc/pacman.d/gnupg/",
                    "SigLevel = Required DatabaseOptional",
                    "LocalFileSigLevel = Required",
                ]
            else:
                conf_lines += [
                    "SigLevel = Optional",
                    "LocalFileSigLevel = Optional",
                ]
            conf_file.write_text("\n".join(conf_lines) + "\n", encoding="utf-8")
            (tmp_path / "root").mkdir()

            res = subprocess.run(
                [str(PACMAN), "--config", str(conf_file), "-U", "--nodeps", "--nodeps", "--noconfirm", str(pkg_copy)],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertIn("installing base", res.stdout)

            qi = subprocess.run(
                [str(PACMAN), "--config", str(conf_file), "-Qi", "base"],
                capture_output=True,
                text=True,
                check=True,
            )
            if Path("/opt/pacman/etc/pacman.d/gnupg/pubring.gpg").is_file():
                self.assertIn("Validated By    : Signature", qi.stdout)

            qkk = subprocess.run(
                [str(PACMAN), "--config", str(conf_file), "-Qkk", "base"],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertNotIn("no mtree file", qkk.stdout)
            self.assertTrue((db_dir / "local").is_dir())

    def test_no_external_dylib_leaks_in_pacman_and_prismlauncher(self) -> None:
        targets = [
            Path("/opt/pacman/bin/pacman"),
            Path("/opt/pacman/bin/gpg"),
            Path("/opt/pacman/lib/libgcrypt.20.dylib"),
            Path("/opt/pacman/lib/libksba.8.dylib"),
            Path("/opt/pacman/Applications/prismlauncher.app/Contents/MacOS/prismlauncher"),
        ]
        for bin_path in targets:
            if not bin_path.is_file():
                continue
            with self.subTest(binary=str(bin_path)):
                out = subprocess.check_output(["/usr/bin/otool", "-L", str(bin_path)], text=True)
                for forbidden in ("/opt/homebrew", "/opt/local", "/usr/local"):
                    self.assertNotIn(forbidden, out, f"External leak {forbidden} in {bin_path}")


if __name__ == "__main__":
    unittest.main()
