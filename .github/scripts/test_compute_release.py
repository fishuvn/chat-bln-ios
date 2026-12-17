import os
import runpy
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace

release = SimpleNamespace(**runpy.run_path(str(Path(__file__).with_name("compute-release.py"))))

assert release.parse_version("v4.0.5") == (4, 0, 5)
assert release.bump_version((4, 0, 5), "patch") == (4, 0, 6)
assert release.bump_version((4, 0, 10), "patch") == (4, 1, 0)
assert release.bump_version((4, 10, 10), "patch") == (5, 0, 0)
assert release.compute_build_number((4, 0, 5)) == 40005
assert release.parse_version("4.00.5") is None
assert release.parse_version("4.0.a") is None
release.validate_version((4, 0, 5))
for invalid in ((4, 0, 11), (4, 11, 0), (10000, 0, 0)):
    try:
        release.validate_version(invalid)
    except ValueError:
        pass
    else:
        raise AssertionError(invalid)
script = Path(__file__).with_name("compute-release.py").resolve()
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    subprocess.run(["git", "init", "-q"], cwd=root, check=True)
    subprocess.run(["git", "-c", "user.name=QA", "-c", "user.email=qa@example.invalid",
                    "commit", "-qm", "fixture", "--allow-empty"], cwd=root, check=True)
    subprocess.run(["git", "tag", "v4.0.5"], cwd=root, check=True)
    (root / "VERSION").write_text("4.0.5\n")
    project = root / "ChatBLN.xcodeproj/project.pbxproj"
    project.parent.mkdir()
    project.write_text("MARKETING_VERSION = 4.0.5; CURRENT_PROJECT_VERSION = 40005;")
    (root / "project.yml").write_text('MARKETING_VERSION: "4.0.5"\nCURRENT_PROJECT_VERSION: "40005"')
    cmd = [sys.executable, str(script), "--platform", "QA", "--apply-files"]
    env = {k: v for k, v in os.environ.items() if k != "GITHUB_OUTPUT"}
    for invalid in ("4.0.5", "3.0.0", "bad"):
        assert subprocess.run(cmd + ["--explicit-version", invalid], cwd=root, env=env, capture_output=True).returncode
        assert not (root / "CHANGELOG.md").exists()
    subprocess.run(cmd, cwd=root, env=env, check=True)
    assert (root / "VERSION").read_text().strip() == "4.0.6"
    assert "v4.0.6" in (root / "CHANGELOG.md").read_text(encoding="utf-8")
    assert project.read_text() == "MARKETING_VERSION = 4.0.6; CURRENT_PROJECT_VERSION = 40006;"
    assert (root / "project.yml").read_text() == 'MARKETING_VERSION: "4.0.6"\nCURRENT_PROJECT_VERSION: "40006"'
print("release version checks passed")
