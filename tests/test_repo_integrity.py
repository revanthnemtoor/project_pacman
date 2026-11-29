"""Non-destructive integrity tests for the active package repository and configs."""

from __future__ import annotations

import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BSDTAR = "/opt/pacman/bin/bsdtar"


class RepoIntegrityTests(unittest.TestCase):
    def test_pacman_conf_enforces_signatures(self) -> None:
        conf_text = (ROOT / "configs" / "pacman.conf").read_text(encoding="utf-8")
        self.assertIn("SigLevel    = Required DatabaseOptional", conf_text)
        self.assertIn("LocalFileSigLevel = Required", conf_text)
        self.assertIn("RemoteFileSigLevel = Required", conf_text)
        self.assertIn("SigLevel = PackageRequired DatabaseOptional", conf_text)

        install_text = (ROOT / "install.sh").read_text(encoding="utf-8")
        self.assertIn("LocalFileSigLevel = Required", install_text)

    def test_all_pkgbuilds_pass_bash_syntax_check(self) -> None:
        pkgbuilds = sorted((ROOT / "packages").rglob("PKGBUILD"))
        self.assertGreater(len(pkgbuilds), 100)
        for pb in pkgbuilds:
            with self.subTest(pkgbuild=str(pb.relative_to(ROOT))):
                res = subprocess.run(
                    ["/bin/bash", "-n", str(pb)],
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(res.returncode, 0, res.stderr)

    def test_repo_databases_and_signatures_exist(self) -> None:
        for repo in ("core", "extra"):
            rdir = ROOT / repo
            for arch in ("darwin_x86_64", "darwin_arm64"):
                for suffix in (".db", ".db.tar.gz", ".files", ".files.tar.gz"):
                    db_file = rdir / f"{repo}-{arch}{suffix}"
                    sig_file = rdir / f"{repo}-{arch}{suffix}.sig"
                    self.assertTrue(db_file.is_file(), f"Missing {db_file}")
                    self.assertTrue(sig_file.is_file(), f"Missing {sig_file}")
                    self.assertGreater(db_file.stat().st_size, 0)
                    self.assertGreater(sig_file.stat().st_size, 0)

    def test_all_archives_signed_and_x86_64_have_mtree(self) -> None:
        has_bsdtar = Path(BSDTAR).is_file() or shutil.which("bsdtar") is not None
        self.assertTrue(has_bsdtar, "bsdtar not available to inspect .MTREE")
        tar_bin = BSDTAR if Path(BSDTAR).is_file() else "bsdtar"

        for repo in ("core", "extra"):
            pkgs = sorted((ROOT / repo).glob("*.pkg.tar.zst"))
            self.assertGreater(len(pkgs), 0)
            for pkg in pkgs:
                sig = pkg.with_name(pkg.name + ".sig")
                self.assertTrue(sig.is_file(), f"Missing signature: {sig.name}")
                self.assertGreater(sig.stat().st_size, 0, f"Empty signature: {sig.name}")
                if pkg.name.endswith("-darwin_x86_64.pkg.tar.zst"):
                    entries = subprocess.check_output(
                        [tar_bin, "-tf", str(pkg)],
                        text=True,
                    ).splitlines()
                    self.assertIn(".MTREE", entries, f"Missing .MTREE in {repo}/{pkg.name}")

    def test_prismlauncher_and_deps_present(self) -> None:
        for name in ("cmark", "qrencode", "tomlplusplus", "prismlauncher"):
            self.assertTrue((ROOT / "packages" / "extra" / name / "PKGBUILD").is_file())
            matches = list((ROOT / "extra").glob(f"{name}-*-darwin_x86_64.pkg.tar.zst"))
            self.assertEqual(len(matches), 1, f"Expected 1 x86_64 archive for {name}, got {matches}")


if __name__ == "__main__":
    unittest.main()
