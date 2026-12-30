"""Optional isolated Chromium test. Reuses neither the user's profile nor their endpoints."""
import os
import subprocess
import tempfile
from pathlib import Path

from integration import HITS, fixtures

browser = Path(os.environ.get("ROUTEPIN_BROWSER", "/Applications/ego lite.app/Contents/MacOS/ego lite"))
if not browser.is_file():
    raise SystemExit("Set ROUTEPIN_BROWSER to a Chromium executable first.")

with fixtures() as port, tempfile.TemporaryDirectory(prefix="RoutePin-Test-") as profile:
    for suffix, expected in [("33", "A"), ("42", "B")]:
        result = subprocess.run([
            str(browser), "--headless=new", "--no-first-run", "--no-default-browser-check",
            "--disable-background-networking", "--disable-component-update", "--disable-sync",
            "--disable-extensions", "--disable-default-apps", "--use-mock-keychain",
            "--user-data-dir=" + profile, f"--proxy-pac-url=http://127.0.0.1:{port}/routepin.pac",
            "--dump-dom", "http://192.0.2." + suffix + "/routepin-test",
        ], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        proof = f"RoutePin-{expected}".encode()
        assert result.returncode == 0 and proof in result.stdout, (
            "Browser did not render the fixture", result.returncode, len(result.stdout),
            len(HITS), result.stderr[:300])
        assert any(label.decode() == expected and b"/routepin-test" in line for label, line, _ in HITS)
        print(f"PASS  {browser.name} / isolated profile / PAC / upstream {expected}")
