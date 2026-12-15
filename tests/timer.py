"""Exercise the packaged macOS timer without registering an agent or changing battery settings."""

from pathlib import Path
import subprocess
import tempfile
import time
from zipfile import ZipFile


with tempfile.TemporaryDirectory(prefix="alfred timer ") as directory:
    root = Path(directory)
    with ZipFile(Path(__file__).resolve().parents[1] / "Battery Charging.alfredworkflow") as archive:
        helper = Path(archive.extract("battery-charge", root))
    helper.chmod(0o700)
    queue = root / "pending"
    queue.mkdir()
    deadline = queue / "deadline"
    callback = root / "log.pl"
    callback.write_text('print join(" ", @ARGV);')

    def replace(end):
        temporary = root / "new"
        temporary.write_text(str(end))
        temporary.replace(deadline)

    def start():
        return subprocess.Popen([helper, "timer", queue, callback], stdout=subprocess.PIPE, text=True)

    def check(worker, expected):
        try:
            result = worker.communicate(timeout=6)[0]
            assert worker.returncode == 0 and result == expected, (worker.returncode, result)
        finally:
            if worker.poll() is None:
                worker.kill()
                worker.wait()

    check(start(), "")
    now = int(time.time())
    replace(now - 60)
    check(start(), f"expire {now - 60}")
    replace(now + 600)
    worker = start()
    time.sleep(0.25)
    assert worker.poll() is None
    deadline.unlink()
    check(worker, "")
    replace(int(time.time()) + 2)
    worker = start()
    time.sleep(0.25)
    replace(int(time.time()) + 600)
    time.sleep(2)
    assert worker.poll() is None, "expired at the superseded time"
    new_end = int(time.time()) + 2
    replace(new_end)
    check(worker, f"expire {new_end}")
    assert time.time() >= new_end
    print("Timer passed idle, overdue, cancel, extend, shorten and automatic expiry checks.")
