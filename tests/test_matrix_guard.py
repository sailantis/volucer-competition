#!/usr/bin/env python3
"""`matrix.sh` refuses a binary it cannot trace to a clean checkout.

Run with:  python3 -m unittest discover -s tests -v

The run that motivated this guard measured `2f97ff2c`, the inline prefork
reactor that had been reset out of `main` and lived only on an untracked VM
branch, and captioned the grid as rc.3. `meta.txt` recorded the commit only
after the run; the harness started without asking whether the binary came from
a release at all. Each test below builds a throwaway git checkout beside a
stub `volucer` binary and asserts the guard's answer before any cell runs.
"""

import os
import re
import shlex
import shutil
import subprocess
import tempfile
import unittest
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MATRIX = ROOT / "scripts" / "matrix.sh"
VOLUCER_VERSION = "0.10.0-rc.5"
WINDOWS = os.name == "nt"
_WINDOWS_PATH = re.compile(r"^[A-Za-z]:[\\/]")
# The knobs this suite sets. A WSL wrapper re-exports them by hand: the env a
# Windows process hands to `bash` does not cross the boundary.
WSL_FORWARDED = (
    "HOME", "BIN", "ROOT", "RUNDIR", "ARMS", "EMBEDDED_MODULE", "RR", "FP",
    "EPHPM", "NGINX", "TLS", "CLIENT_SSH", "REQUIRE_TAG", "ALLOW_DIRTY",
)


@lru_cache(maxsize=None)
def _bash_is_wsl():
    """True when the `bash` on PATH is the WSL2 Linux shell, not e.g. Git Bash."""
    if not WINDOWS:
        return False
    try:
        result = subprocess.run(
            ["bash", "-c", "uname -r"],
            capture_output=True, text=True, timeout=60,
        )
    except (OSError, subprocess.SubprocessError):
        return False
    kernel = result.stdout.lower()
    return "microsoft" in kernel or "wsl" in kernel


@lru_cache(maxsize=None)
def wsl_path(path):
    """Windows Python talks to a WSL `bash`: hand it paths it can open.

    `bash <windows path>` mangles the backslashes, and `bash -c` arguments plus
    the env passed to the child do not survive the Windows boundary at all.
    """
    text = str(path).replace("\\", "/")
    result = subprocess.run(
        ["bash", "-c", f"wslpath -u {shlex.quote(text)}"],
        capture_output=True, text=True, timeout=60,
    )
    translated = result.stdout.strip()
    if result.returncode == 0 and translated.startswith("/"):
        return translated
    return "/mnt/" + text[0].lower() + text[2:]


def _write(path, text):
    """Write LF endings: CRLF breaks WSL shebangs and makes git see the fixture as dirty."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


@unittest.skipUnless(shutil.which("bash") and shutil.which("git"),
                     "the guard is exercised through bash and git")
class MatrixSourceGuardTest(unittest.TestCase):

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="matrix-guard-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.home = self.tmp / "home"
        self.bin_dir = self.tmp / "bin"
        self.root = self.tmp / "app"
        self.repo = self.tmp / "volucer"
        for path in (self.home, self.bin_dir, self.root / "vendor",
                     self.root / "data", self.repo / "target" / "release"):
            path.mkdir(parents=True, exist_ok=True)
        _write(self.root / "composer.json", "{}")
        _write(self.root / "data" / "bench.sqlite", "")
        _write(self.tmp / "module.so", "")
        for name in ("php", "php-cgi", "php-fpm", "nginx", "wrk"):
            self._script(self.bin_dir / name, "#!/bin/sh\nexit 0\n")
        self._script(self.bin_dir / "true", "#!/bin/sh\nexit 0\n")
        self.volucer = self.repo / "target" / "release" / "volucer"
        self._script(
            self.volucer,
            "#!/bin/sh\n"
            "if [ \"$1\" = version ]; then\n"
            f"  echo \"volucer {VOLUCER_VERSION}\"\n"
            "  echo \"  backends:         worker, embedded_language, embedded_prefork\"\n"
            "fi\n",
        )
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "user.name", "test")
        _write(self.repo / ".gitignore", "target/\n")
        _write(self.repo / "a.txt", "a\n")
        self.git("add", ".gitignore", "a.txt")
        self.git("commit", "-qm", "one")
        self.git("tag", f"v{VOLUCER_VERSION}")

    # -- helpers ---------------------------------------------------------

    def _script(self, path, text):
        _write(path, text)
        path.chmod(0o755)

    def git(self, *args):
        return subprocess.run(
            ["git", "-C", str(self.repo), *args],
            check=True, capture_output=True, text=True,
        ).stdout.strip()

    def _matrix_env(self, overrides):
        env = os.environ.copy()
        env.update({
            "PATH": f"{self.bin_dir}:{env.get('PATH', '')}",
            "HOME": str(self.home),
            "BIN": str(self.volucer),
            "ROOT": str(self.root),
            "RUNDIR": str(self.tmp / "run"),
            "ARMS": "volucer-embedded",
            "EMBEDDED_MODULE": str(self.tmp / "module.so"),
            "RR": str(self.bin_dir / "true"),
            "FP": str(self.bin_dir / "true"),
            "EPHPM": "",
            "NGINX": str(self.bin_dir / "nginx"),
            "TLS": "off",
            "CLIENT_SSH": "",
            "REQUIRE_TAG": "1",
        })
        env.update(overrides)
        return env

    def _wsl_wrapper(self, env):
        """A shim that re-exports the env inside WSL and runs matrix.sh there.

        Windows does not pass these variables across the WSL boundary, `bash
        <windows path>` eats the backslashes and `bash -c` drops positional
        arguments, so the only reliable channel is a script file.
        """
        lines = ["#!/bin/sh"]
        for key in WSL_FORWARDED:
            if key not in env:
                continue
            value = env[key]
            if _WINDOWS_PATH.match(value):
                value = wsl_path(value)
            lines.append(f"export {key}={shlex.quote(value)}")
        lines.append(
            f"export PATH={shlex.quote(wsl_path(self.bin_dir))}" + ':"$PATH"'
        )
        lines.append(f"exec bash {shlex.quote(wsl_path(MATRIX))}")
        wrapper = self.tmp / "run-matrix.sh"
        _write(wrapper, "\n".join(lines) + "\n")
        return wrapper

    def run_matrix(self, **overrides):
        env = self._matrix_env(overrides)
        if _bash_is_wsl():
            wrapper = self._wsl_wrapper(env)
            return subprocess.run(
                ["bash", wsl_path(wrapper)],
                cwd=str(ROOT), capture_output=True, text=True, timeout=60,
            )
        return subprocess.run(
            ["bash", str(MATRIX)],
            cwd=str(ROOT), env=env, capture_output=True, text=True, timeout=60,
        )

    def assertRefused(self, result, needle):
        output = result.stdout + result.stderr
        self.assertNotEqual(result.returncode, 0, output)
        self.assertIn("FATAL:", output)
        self.assertIn(needle, output)

    def meta(self):
        return (self.tmp / "run" / "meta.txt").read_text(encoding="utf-8")

    # -- tests -----------------------------------------------------------

    def test_a_clean_tagged_checkout_is_accepted(self):
        result = self.run_matrix()
        self.assertNotIn("FATAL: the Volucer checkout", result.stdout + result.stderr)
        meta = self.meta()
        self.assertIn(f"volucer tag: v{VOLUCER_VERSION}", meta)
        self.assertIn("volucer branch: main", meta)
        self.assertNotIn("source guard: overrides in force", meta)

    def test_uncommitted_changes_are_refused(self):
        _write(self.repo / "a.txt", "changed\n")
        self.assertRefused(self.run_matrix(), "has uncommitted changes")

    def test_a_commit_off_main_is_refused(self):
        self.git("checkout", "-q", "-b", "experiment")
        _write(self.repo / "a.txt", "experiment\n")
        self.git("commit", "-qam", "experiment")
        self.assertRefused(
            self.run_matrix(REQUIRE_TAG="0"), "on neither main nor origin/main"
        )

    def test_the_tag_has_to_match_the_binary_version(self):
        self.git("tag", "-d", f"v{VOLUCER_VERSION}")
        self.git("tag", "v0.10.0-rc.4")
        self.assertRefused(self.run_matrix(), "tag and the version have to agree")

    def test_require_tag_refuses_an_untagged_commit_on_main(self):
        _write(self.repo / "a.txt", "ahead\n")
        self.git("commit", "-qam", "ahead of the tag")
        self.assertRefused(self.run_matrix(), "REQUIRE_TAG=1 needs")

    def test_a_binary_without_a_checkout_is_refused(self):
        plain = self.tmp / "plain" / "target" / "release" / "volucer"
        plain.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(self.volucer, plain)
        self.assertRefused(self.run_matrix(BIN=str(plain)), "no git checkout beside")

    def test_an_allow_override_is_recorded_as_a_sweep(self):
        _write(self.repo / "a.txt", "changed\n")
        result = self.run_matrix(ALLOW_DIRTY="1")
        self.assertNotIn("FATAL: the Volucer checkout", result.stdout + result.stderr)
        meta = self.meta()
        self.assertIn("volucer ref: ", meta)
        self.assertIn("(working tree modified)", meta)
        self.assertIn("source guard: overrides in force: ALLOW_DIRTY", meta)


if __name__ == "__main__":
    unittest.main()
