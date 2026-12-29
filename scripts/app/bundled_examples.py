"""Only these public files may be copied into application distributions."""
from pathlib import Path
import shutil


SCENARIO = "重生高中之我的大脑有AI.vela"
EXAMPLES = (SCENARIO, "extension-story-stats.json")


def copy_examples(workspace: Path, root: Path):
    target = root / "samples"
    target.mkdir(parents=True, exist_ok=True)
    for name in EXAMPLES:
        shutil.copyfile(workspace / "samples" / name, target / name)
