"""Isolated unit tests for converter models, normalization, and PKGBUILD/repo generation."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from pacman_macos.dependencies import DependencyNormalizer
from pacman_macos.package import Package
from pacman_macos.pkgbuild import PKGBUILDBuilder
from pacman_macos.repository import RepositoryBuilder


class ConverterTests(unittest.TestCase):
    def test_package_json_roundtrip(self) -> None:
        pkg = Package(
            name="git",
            version="2.55.0",
            description="Distributed version control system",
            depends=["curl", "openssl"],
            license=["GPL-2.0-only"],
        )
        data = json.loads(pkg.to_json())
        self.assertEqual(data["name"], "git")
        self.assertEqual(data["version"], "2.55.0")
        self.assertEqual(data["depends"], ["curl", "openssl"])

    def test_dependency_normalizer(self) -> None:
        pkg = Package(
            name="openssl@3",
            version="3.4.1",
            depends=["zlib", "curl", "python@3.13", "icu4c@78", "pcre2@10.45"],
            makedepends=["gnu-tar", "gnu-sed"],
        )
        DependencyNormalizer.normalize_package(pkg)
        self.assertEqual(pkg.name, "openssl")
        self.assertEqual(pkg.depends, ["icu", "pcre2", "python"])
        self.assertEqual(pkg.makedepends, ["sed", "tar"])

    def test_pkgbuild_and_repository_isolated_in_tempdir(self) -> None:
        pkg = Package(
            name="demo-tool",
            version="1.2.3",
            description="Sample tool",
            homepage="https://example.org/demo-tool",
            license=["MIT"],
            depends=["openssl"],
        )
        with tempfile.TemporaryDirectory(prefix="pacman_test_repo_") as tmp:
            tmp_path = Path(tmp)
            pkg_dir = RepositoryBuilder(str(tmp_path / "packages")).create(pkg)
            self.assertTrue(pkg_dir.is_dir())
            pkgbuild_path = pkg_dir / "PKGBUILD"
            self.assertTrue(pkgbuild_path.is_file())
            text = PKGBUILDBuilder(pkg).text()
            self.assertIn("pkgname=demo-tool", text)
            self.assertIn("pkgver=1.2.3", text)
            self.assertIn("darwin_arm64", text)
            self.assertIn("darwin_x86_64", text)


if __name__ == "__main__":
    unittest.main()
