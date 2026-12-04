"""Tests for ci/version.py."""
import subprocess
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ci"))
import version  # noqa: E402


def git(cwd, *args):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *args], cwd=cwd, check=True, capture_output=True)


def commit(cwd, name, text="x"):
    (cwd / name).write_text(text)
    git(cwd, "add", name)
    git(cwd, "commit", "-m", name)


@pytest.fixture
def repo(tmp_path, monkeypatch):
    git(tmp_path, "init", "-q")
    (tmp_path / "VERSION_BASE").write_text("0.1\n")
    git(tmp_path, "add", "VERSION_BASE")
    git(tmp_path, "commit", "-m", "base")
    monkeypatch.setattr(version, "BASE_FILE", tmp_path / "VERSION_BASE")
    return tmp_path


def test_patch_starts_at_zero(repo):
    assert version.compute(repo, repo / "VERSION_BASE") == "0.1.0"


def test_each_commit_raises_the_patch(repo):
    seen = [version.compute(repo, repo / "VERSION_BASE")]
    for i in range(3):
        commit(repo, f"f{i}")
        seen.append(version.compute(repo, repo / "VERSION_BASE"))
    assert seen == ["0.1.0", "0.1.1", "0.1.2", "0.1.3"]


def test_new_minor_restarts_the_patch(repo):
    commit(repo, "a")
    commit(repo, "b")
    (repo / "VERSION_BASE").write_text("0.2\n")
    git(repo, "add", "VERSION_BASE")
    git(repo, "commit", "-m", "bump")
    assert version.compute(repo, repo / "VERSION_BASE") == "0.2.0"
    commit(repo, "c")
    assert version.compute(repo, repo / "VERSION_BASE") == "0.2.1"


def test_bad_base_is_refused(tmp_path):
    bad = tmp_path / "VERSION_BASE"
    bad.write_text("1.2.3\n")
    with pytest.raises(SystemExit):
        version.read_base(bad)


def test_stamp_rewrites_the_three_keys(tmp_path):
    project = tmp_path / "project.godot"
    project.write_text('config/version="0.1.0"\ncrash_reporter/app_version="0.1.0"\ncrash_reporter/build_id="0.1.0"\nother="0.1.0"\n')
    version.stamp("0.1.7", project)
    text = project.read_text()
    assert text.count('"0.1.7"') == 3 and 'other="0.1.0"' in text


def test_stamp_rejects_a_bad_version(tmp_path):
    with pytest.raises(SystemExit):
        version.stamp("0.1", tmp_path / "project.godot")


def test_the_real_project_can_be_stamped(tmp_path):
    real = Path(__file__).resolve().parents[2] / "project.godot"
    copy = tmp_path / "project.godot"
    copy.write_text(real.read_text(encoding="utf-8"), encoding="utf-8")
    version.stamp("9.8.7", copy)
    assert copy.read_text(encoding="utf-8").count('"9.8.7"') == 3