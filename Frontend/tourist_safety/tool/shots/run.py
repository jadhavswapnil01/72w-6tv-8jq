"""Pictures of screens without a phone.

  python tool/shots/run.py tool/shots/example_chat.dart

The file is a Flutter test that calls shot(tester, name, widget) from shot_lib.dart; the pictures land in build/shots.
fake_map.dart stands in for Google's map. Invented people and trips only: the repository is public.
"""
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
APP = HERE.parents[1]


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    run = APP / "test" / "tmp_shot"
    run.mkdir(exist_ok=False)
    try:
        for name in ("shot_lib.dart", "fake_map.dart"):
            shutil.copy(HERE / name, run / name)
        shutil.copy(sys.argv[1], run / "shot_test.dart")
        flutter = shutil.which("flutter") or sys.exit("flutter is not on the PATH")
        return subprocess.run([flutter, "test", "--no-pub", "--dart-define=API_BASE_URL=http://server.test/api",
                               "--dart-define=PLACES_API_KEY=k", "-r", "failures-only", "test/tmp_shot/shot_test.dart"],
                              cwd=APP).returncode
    finally:
        shutil.rmtree(run)


if __name__ == "__main__":
    sys.exit(main())
