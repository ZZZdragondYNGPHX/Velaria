"""Clean only the generated paths owned by a stopped Android build."""
import json
from pathlib import Path
import sys

from package_android_release import clear_generated

if __name__ == '__main__':
    run = Path(sys.argv[1]).resolve(strict=True)
    print(json.dumps({'removedIntermediates': clear_generated(run)}))
