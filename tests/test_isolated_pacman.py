"""Fully isolated pacman transaction, integrity, and negative tests.

All tests run exclusively inside tempfile.TemporaryDirectory with temporary
RootDir, DBPath, CacheDir, HookDir, LogFile, and ephemeral GPGDir keyrings,
never reading from or mutating live /opt/pacman configuration or databases.
"""

from __future__ import annotations

import gzip
import os
import platform
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

PACMAN = Path("/opt/pacman/bin/pacman")
REPO_ADD = Path("/opt/pacman/bin/repo-add")
BSDTAR = Path("/opt/pacman/bin/bsdtar")
ZSTD = Path("/opt/pacman/bin/zstd")
GPG = Path("/opt/pacman/bin/gpg")


def _darwin_arch() -> str:
    machine = platform.machine()
    return "darwin_arm64" if machine == "arm64" else "darwin_x86_64"


def _build_synthetic_pkg(
    out_dir: Path,
    name: str,
    version: str,
    files: dict[str, bytes],
    *,
    gpghome: Path | None = None,
) -> Path:
    """Create a valid .pkg.tar.zst (with .PKGINFO and .MTREE) in a temp staging dir."""
    arch = _darwin_arch()
    stage = out_dir / f"stage_{name}"
    stage.mkdir(parents=True, exist_ok=True)
    for rel_path, content in files.items():
        target = stage / rel_path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)

    total_size = sum(len(c) for c in files.values())
    (stage / ".PKGINFO").write_text(
        "\n".join([
            f"pkgname = {name}",
            f"pkgbase = {name}",
            f"pkgver = {version}",
            "pkgdesc = Isolated test package",
            "url = https://example.org",
            "builddate = 1796000000",
            "packager = Test Runner <test@example.com>",
            f"size = {total_size}",
            f"arch = {arch}",
            "license = MIT",
        ]) + "\n",
        encoding="utf-8",
    )

    entries = [".PKGINFO"] + sorted(
        p.relative_to(stage).as_posix()
        for p in stage.rglob("*")
        if p.relative_to(stage).as_posix() != ".PKGINFO"
    )
    null_entries = "\0".join(entries).encode("utf-8") + b"\0"
    env_c = {**os.environ, "LANG": "C"}

    mtree_proc = subprocess.run(
        [
            str(BSDTAR), "-cnf", "-",
            "--format=mtree",
            "--options=!all,use-set,type,uid,gid,mode,time,size,sha256,link",
            "--null", "--files-from", "-", "--exclude", ".MTREE",
        ],
        cwd=str(stage),
        input=null_entries,
        capture_output=True,
        check=True,
        env=env_c,
    )
    (stage / ".MTREE").write_bytes(gzip.compress(mtree_proc.stdout, mtime=0))

    archive_entries = [".MTREE"] + entries
    tar_proc = subprocess.run(
        [str(BSDTAR), "--no-fflags", "--no-read-sparse", "-cnf", "-", "--null", "--files-from", "-"],
        cwd=str(stage),
        input="\0".join(archive_entries).encode("utf-8") + b"\0",
        capture_output=True,
        check=True,
        env=env_c,
    )
    pkg_path = out_dir / f"{name}-{version}-{arch}.pkg.tar.zst"
    subprocess.run(
        [str(ZSTD), "-3", "-q", "-f", "-o", str(pkg_path)],
        input=tar_proc.stdout,
        check=True,
    )

    if gpghome is not None:
        subprocess.run(
            [
                str(GPG), "--homedir", str(gpghome),
                "--agent-program", "/opt/pacman/bin/gpg-agent",
                "--pinentry-mode", "loopback",
                "--detach-sign", "--batch", "--yes", str(pkg_path),
            ],
            check=True,
            capture_output=True,
        )
    return pkg_path


def _create_ephemeral_key(gnupg_dir: Path, identity: str) -> str:
    gnupg_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(gnupg_dir, 0o700)
    (gnupg_dir / "gpg-agent.conf").write_text("allow-loopback-pinentry\n", encoding="utf-8")
    subprocess.run(
        [
            str(GPG), "--homedir", str(gnupg_dir),
            "--agent-program", "/opt/pacman/bin/gpg-agent",
            "--pinentry-mode", "loopback",
            "--batch", "--passphrase", "",
            "--quick-generate-key", identity, "ed25519", "sign", "never",
        ],
        check=True,
        capture_output=True,
    )
    out = subprocess.check_output(
        [str(GPG), "--homedir", str(gnupg_dir), "--with-colons", "--list-secret-keys"],
        text=True,
    )
    for line in out.splitlines():
        if line.startswith("fpr:"):
            return line.split(":")[9]
    raise RuntimeError("Failed to read generated fingerprint")


class _IsolatedPacmanEnv:
    def __init__(self, base_dir: Path) -> None:
        self.base = base_dir
        self.root_dir = base_dir / "root"
        self.db_dir = base_dir / "db"
        self.cache_dir = base_dir / "cache"
        self.hook_dir = base_dir / "hooks"
        # Short directory names keep Unix sockets below macOS 104-byte sun_path limit
        self.gnupg_dir = base_dir / "pg"
        self.signer_dir = base_dir / "sg"
        self.pkg_dir = base_dir / "pkgs"
        self.log_file = base_dir / "pacman.log"
        self.conf_file = base_dir / "pacman.conf"

        for d in (self.root_dir, self.db_dir, self.cache_dir, self.hook_dir, self.pkg_dir):
            d.mkdir(parents=True, exist_ok=True)

        self.trusted_fpr = _create_ephemeral_key(self.signer_dir, "Isolated Trusted <trusted@example.com>")
        pub = subprocess.check_output(
            [str(GPG), "--homedir", str(self.signer_dir), "--export", self.trusted_fpr],
        )
        self.gnupg_dir.mkdir(parents=True, exist_ok=True)
        os.chmod(self.gnupg_dir, 0o700)
        (self.gnupg_dir / "gpg-agent.conf").write_text("allow-loopback-pinentry\n", encoding="utf-8")
        subprocess.run(
            [str(GPG), "--homedir", str(self.gnupg_dir), "--batch", "--import"],
            input=pub,
            check=True,
            capture_output=True,
        )
        subprocess.run(
            [str(GPG), "--homedir", str(self.gnupg_dir), "--import-ownertrust"],
            input=f"{self.trusted_fpr}:6:\n".encode("utf-8"),
            check=True,
            capture_output=True,
        )

        self.conf_file.write_text(
            "\n".join([
                "[options]",
                f"RootDir = {self.root_dir}/",
                f"DBPath = {self.db_dir}/",
                f"CacheDir = {self.cache_dir}/",
                f"HookDir = {self.hook_dir}/",
                f"LogFile = {self.log_file}",
                f"GPGDir = {self.gnupg_dir}/",
                "Architecture = auto any",
                "SigLevel = Required DatabaseOptional",
                "LocalFileSigLevel = Required",
                "RemoteFileSigLevel = Required",
            ]) + "\n",
            encoding="utf-8",
        )

    def kill_agents(self, *extra_dirs: Path) -> None:
        gpgconf = Path("/opt/pacman/bin/gpgconf")
        if not gpgconf.is_file():
            return
        for d in (self.gnupg_dir, self.signer_dir, *extra_dirs):
            if d.is_dir():
                subprocess.run(
                    [str(gpgconf), "--homedir", str(d), "--kill", "all"],
                    check=False,
                    capture_output=True,
                )

    def run_pacman(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [str(PACMAN), "--config", str(self.conf_file), *args],
            capture_output=True,
            text=True,
        )


@unittest.skipUnless(
    PACMAN.is_file() and BSDTAR.is_file() and ZSTD.is_file() and GPG.is_file(),
    "pacman / bsdtar / zstd / gpg toolchain required",
)
class IsolatedPacmanTests(unittest.TestCase):
    @staticmethod
    def _tmp() -> tempfile.TemporaryDirectory[str]:
        return tempfile.TemporaryDirectory(prefix="pm_", dir="/tmp")

    def test_full_isolated_lifecycle_verify_tamper_detect_and_remove(self) -> None:
        with self._tmp() as tmp:
            env = _IsolatedPacmanEnv(Path(tmp))
            rel_file = "opt/pacman/share/isolated-test/hello.txt"
            pkg = _build_synthetic_pkg(
                env.pkg_dir,
                "iso-hello",
                "1.0.0-1",
                {rel_file: b"hello isolated world\n"},
                gpghome=env.signer_dir,
            )

            # Repo DB roundtrip inside temp dir
            if REPO_ADD.is_file():
                subprocess.run(
                    [str(REPO_ADD), "-q", str(env.pkg_dir / "isolated.db.tar.gz"), str(pkg)],
                    check=True,
                )
                self.assertTrue((env.pkg_dir / "isolated.db.tar.gz").is_file())

            # Install signed package under LocalFileSigLevel = Required
            ins = env.run_pacman("-U", "--noconfirm", str(pkg))
            self.assertEqual(ins.returncode, 0, ins.stderr)
            self.assertIn("installing iso-hello", ins.stdout)

            # Query metadata and files
            qi = env.run_pacman("-Qi", "iso-hello")
            self.assertEqual(qi.returncode, 0, qi.stderr)
            self.assertIn("Validated By    : Signature", qi.stdout)

            ql = env.run_pacman("-Ql", "iso-hello")
            self.assertEqual(ql.returncode, 0, ql.stderr)
            self.assertIn("hello.txt", ql.stdout)

            # Verify .MTREE clean check before modification
            qkk_ok = env.run_pacman("-Qkk", "iso-hello")
            self.assertEqual(qkk_ok.returncode, 0, qkk_ok.stderr)
            self.assertIn("0 missing files", qkk_ok.stdout)
            self.assertIn("0 content mismatches", qkk_ok.stdout)

            # Tamper file inside temp RootDir and verify -Qkk detects it
            installed_file = env.root_dir / rel_file
            installed_file.write_bytes(b"TAMPERED!\n")
            qkk_bad = env.run_pacman("-Qkk", "iso-hello")
            self.assertNotEqual(qkk_bad.returncode, 0)
            self.assertTrue(
                re.search(r"Size mismatch|SHA256 checksum mismatch", qkk_bad.stderr + qkk_bad.stdout),
                qkk_bad.stderr + qkk_bad.stdout,
            )

            # Clean removal
            rem = env.run_pacman("-Rns", "--noconfirm", "iso-hello")
            self.assertEqual(rem.returncode, 0, rem.stderr)
            self.assertFalse(installed_file.exists())
            q_after = env.run_pacman("-Q", "iso-hello")
            self.assertNotEqual(q_after.returncode, 0)
            env.kill_agents()

    def test_negative_unsigned_package_rejected(self) -> None:
        with self._tmp() as tmp:
            env = _IsolatedPacmanEnv(Path(tmp))
            try:
                pkg = _build_synthetic_pkg(
                    env.pkg_dir,
                    "iso-unsigned",
                    "1.0.0-1",
                    {"opt/pacman/share/iso-unsigned/a.txt": b"unsigned\n"},
                    gpghome=None,
                )
                res = env.run_pacman("-U", "--noconfirm", str(pkg))
                self.assertNotEqual(res.returncode, 0)
                self.assertNotEqual(env.run_pacman("-Q", "iso-unsigned").returncode, 0)
            finally:
                env.kill_agents()

    def test_negative_tampered_archive_rejected(self) -> None:
        with self._tmp() as tmp:
            env = _IsolatedPacmanEnv(Path(tmp))
            try:
                pkg = _build_synthetic_pkg(
                    env.pkg_dir,
                    "iso-tampered",
                    "1.0.0-1",
                    {"opt/pacman/share/iso-tampered/a.txt": b"authentic\n"},
                    gpghome=env.signer_dir,
                )
                data = bytearray(pkg.read_bytes())
                data[-10] ^= 0xFF
                pkg.write_bytes(bytes(data))

                res = env.run_pacman("-U", "--noconfirm", str(pkg))
                self.assertNotEqual(res.returncode, 0)
                self.assertNotEqual(env.run_pacman("-Q", "iso-tampered").returncode, 0)
            finally:
                env.kill_agents()

    def test_negative_untrusted_signer_rejected(self) -> None:
        with self._tmp() as tmp:
            env = _IsolatedPacmanEnv(Path(tmp))
            untrusted_dir = env.base / "ug"
            try:
                _create_ephemeral_key(untrusted_dir, "Untrusted <evil@example.com>")
                pkg = _build_synthetic_pkg(
                    env.pkg_dir,
                    "iso-evil",
                    "1.0.0-1",
                    {"opt/pacman/share/iso-evil/a.txt": b"untrusted\n"},
                    gpghome=untrusted_dir,
                )
                res = env.run_pacman("-U", "--noconfirm", str(pkg))
                self.assertNotEqual(res.returncode, 0)
                self.assertNotEqual(env.run_pacman("-Q", "iso-evil").returncode, 0)
            finally:
                env.kill_agents(untrusted_dir)

    def test_negative_file_conflict_rejected(self) -> None:
        with self._tmp() as tmp:
            env = _IsolatedPacmanEnv(Path(tmp))
            try:
                shared = {"opt/pacman/share/conflict/shared.txt": b"owner one\n"}
                pkg1 = _build_synthetic_pkg(env.pkg_dir, "iso-one", "1.0.0-1", shared, gpghome=env.signer_dir)
                pkg2 = _build_synthetic_pkg(env.pkg_dir, "iso-two", "1.0.0-1", shared, gpghome=env.signer_dir)

                self.assertEqual(env.run_pacman("-U", "--noconfirm", str(pkg1)).returncode, 0)
                res2 = env.run_pacman("-U", "--noconfirm", str(pkg2))
                self.assertNotEqual(res2.returncode, 0)
                self.assertIn("exists in filesystem", res2.stderr + res2.stdout)
                self.assertNotEqual(env.run_pacman("-Q", "iso-two").returncode, 0)
            finally:
                env.kill_agents()

    def test_negative_transaction_lockfile_respected(self) -> None:
        with self._tmp() as tmp:
            env = _IsolatedPacmanEnv(Path(tmp))
            try:
                pkg = _build_synthetic_pkg(
                    env.pkg_dir,
                    "iso-locked",
                    "1.0.0-1",
                    {"opt/pacman/share/iso-locked/a.txt": b"locked\n"},
                    gpghome=env.signer_dir,
                )
                (env.db_dir / "db.lck").write_text("999999\n", encoding="utf-8")
                res = env.run_pacman("-U", "--noconfirm", str(pkg))
                self.assertNotEqual(res.returncode, 0)
                self.assertIn("unable to lock database", res.stderr + res.stdout)
            finally:
                env.kill_agents()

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
