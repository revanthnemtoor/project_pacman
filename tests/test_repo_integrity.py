"""Non-destructive integrity and cryptographic verification tests for the repo."""

from __future__ import annotations

import gzip
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BSDTAR = "/opt/pacman/bin/bsdtar"
GPG = "/opt/pacman/bin/gpg"
SIGNING_KEY = "CEC5B78775CA4628"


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

    def test_x86_64_archives_have_valid_mtree_and_disjoint_ownership(self) -> None:
        self.assertTrue(Path(BSDTAR).is_file(), "bsdtar missing")
        owners: dict[str, set[str]] = {}
        for repo in ("core", "extra"):
            pkgs = sorted((ROOT / repo).glob("*-darwin_x86_64.pkg.tar.zst"))
            self.assertGreater(len(pkgs), 100)
            for pkg in pkgs:
                entries = subprocess.check_output(
                    [BSDTAR, "-tf", str(pkg)],
                    text=True,
                ).splitlines()
                self.assertIn(".MTREE", entries, f"Missing .MTREE in {repo}/{pkg.name}")
                self.assertNotIn(
                    "opt/pacman/share/info/dir",
                    entries,
                    f"Forbidden info/dir index in {repo}/{pkg.name}",
                )
                self.assertNotIn("var/", entries, f"Forbidden top-level var/ in {repo}/{pkg.name}")

                mtree_gz = subprocess.check_output(
                    [BSDTAR, "-xOf", str(pkg), ".MTREE"],
                )
                mtree_txt = gzip.decompress(mtree_gz).decode("utf-8", errors="replace")
                self.assertTrue(mtree_txt.startswith("#mtree"), f"Invalid .MTREE header in {pkg.name}")

                payload_files = [e for e in entries if not e.startswith(".") and not e.endswith("/")]
                if payload_files:
                    sample = payload_files[0]
                    self.assertIn(sample, mtree_txt, f"{sample} missing from .MTREE in {pkg.name}")
                for rel_file in payload_files:
                    owners.setdefault(rel_file, set()).add(f"{repo}/{pkg.name}")

        cross_dups = {path: sorted(pkgs) for path, pkgs in owners.items() if len(pkgs) > 1}
        self.assertEqual(
            cross_dups,
            {},
            f"Overlapping non-directory file ownership detected: {cross_dups}",
        )

    @unittest.skipUnless(
        Path(GPG).is_file() and Path("/opt/pacman/etc/pacman.d/gnupg/pubring.gpg").is_file(),
        "gpg or repo public key not available",
    )
    def test_cryptographic_signatures_verify_with_isolated_keyring(self) -> None:
        # Export only the public signing key read-only into an isolated temp GNUPGHOME
        pubkey = subprocess.check_output(
            [
                GPG, "--homedir", "/opt/pacman/etc/pacman.d/gnupg",
                "--export", SIGNING_KEY,
            ]
        )
        with tempfile.TemporaryDirectory(prefix="gpg_verify_") as tmp:
            env = {**os.environ, "GNUPGHOME": tmp}
            subprocess.run([GPG, "--batch", "--import"], input=pubkey, env=env, check=True, capture_output=True)

            verify_targets: list[Path] = []
            for repo in ("core", "extra"):
                rdir = ROOT / repo
                for arch in ("darwin_x86_64", "darwin_arm64"):
                    verify_targets.append(rdir / f"{repo}-{arch}.db.tar.gz")
                    verify_targets.append(rdir / f"{repo}-{arch}.files.tar.gz")
            for name in ("pacman", "libgcrypt", "libksba", "base"):
                verify_targets.extend(sorted((ROOT / "core").glob(f"{name}-*-darwin_x86_64.pkg.tar.zst")))
            for name in ("prismlauncher", "cmark", "qrencode", "tomlplusplus", "fzf", "yazi"):
                verify_targets.extend(sorted((ROOT / "extra").glob(f"{name}-*-darwin_x86_64.pkg.tar.zst")))

            for artifact in verify_targets:
                sig = artifact.with_name(artifact.name + ".sig")
                with self.subTest(artifact=artifact.name):
                    res = subprocess.run(
                        [GPG, "--batch", "--status-fd=1", "--verify", str(sig), str(artifact)],
                        env=env,
                        capture_output=True,
                        text=True,
                    )
                    self.assertEqual(res.returncode, 0, res.stderr)
                    self.assertIn(f"VALIDSIG", res.stdout)
                    self.assertIn(SIGNING_KEY, res.stdout)

    def test_prismlauncher_and_deps_present(self) -> None:
        for name in ("cmark", "qrencode", "tomlplusplus", "prismlauncher"):
            self.assertTrue((ROOT / "packages" / "extra" / name / "PKGBUILD").is_file())
            matches = list((ROOT / "extra").glob(f"{name}-*-darwin_x86_64.pkg.tar.zst"))
            self.assertEqual(len(matches), 1, f"Expected 1 x86_64 archive for {name}, got {matches}")


if __name__ == "__main__":
    unittest.main()
