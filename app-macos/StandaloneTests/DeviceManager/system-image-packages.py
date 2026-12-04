"""Exercise the installed SDK library with a disposable, file-based update site."""

import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from zipfile import ZipFile


source = Path(__file__).resolve().parents[2] / "AndroidHostService/SystemImagePackages.java"
library = Path(sys.argv[1]).resolve(strict=True) / "lib/avdmanager-classpath.jar"
java = Path(os.environ.get("JAVA_HOME", "/usr")) / "bin/java"
image = "system-images;android-36;fixture;arm64-v8a"
support = "extras;fixture;support"
terms = "First condition. Accept? (y/N): Final condition."


def package(site, package_id, file, requires=""):
    archive = site / (file + ".zip")
    with ZipFile(archive, "w") as output:
        output.writestr("payload/" + file, "fixture")
    digest = hashlib.sha1(archive.read_bytes()).hexdigest()
    return f"""<remotePackage path="{package_id}">
      <type-details xsi:type="sys-img:sysImgDetailsType">
        <api-level>36</api-level>
        <tag><id>fixture</id><display>Fixture</display></tag>
        <abi>arm64-v8a</abi>
      </type-details>
      <revision><major>2</major></revision>
      <display-name>Fixture</display-name>
      <uses-license ref="fixture-license"/>{requires}
      <archives><archive><complete>
        <size>{archive.stat().st_size}</size>
        <checksum type="sha1">{digest}</checksum>
        <url>{archive.name}</url>
      </complete></archive></archives>
    </remotePackage>"""


def check(folder):
    site = folder / "site"
    user = folder / "user"
    sdk = folder / "sdk"
    for path in (site, user, sdk):
        path.mkdir()
    catalog = site / "sys-img2-3.xml"
    requires = f'<dependencies><dependency path="{support}"/></dependencies>'
    xml = f"""<sys-img:sdk-sys-img xmlns:sys-img="http://schemas.android.com/sdk/android/repo/sys-img2/03"
        xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <license id="fixture-license" type="text">{terms}</license>
      {package(site, support, "support.txt")}
      {package(site, image, "system.img", requires)}
    </sys-img:sdk-sys-img>"""
    catalog.write_text(xml)
    (user / "repositories.cfg").write_text(f"count=1\nsrc00={catalog.as_uri()}\ndisp00=Fixture\n")
    environment = {
        "ANDROID_HOME": str(sdk), "ANDROID_USER_HOME": str(user),
        "SDK_TEST_BASE_URL": site.as_uri() + "/", "TMPDIR": str(folder),
    }
    cmd = [java, f"-Duser.home={user}", "-Djava.awt.headless=true", "--class-path", library, "--source", "17", source]
    local = sdk / image.replace(";", "/") / "system.img"
    dependency = sdk / support.replace(";", "/") / "support.txt"
    license_file = sdk / "licenses/fixture-license"

    def list_images(mode):
        return json.loads(subprocess.check_output([*cmd, mode], env=environment))["images"]

    assert list_images("list") == [{"id": image, "description": "Fixture", "installed": False}]
    archive = site / "support.txt.zip"
    original = archive.read_bytes()
    actions = {"cancel": "n\n", "decline": "y\nn\n", "replace": "y\ny\n", "resume": "y\n", "install": "y\n"}
    for action, answer in actions.items():
        with subprocess.Popen([*cmd, "install", image], env=environment, text=True,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as installer:
            changes = json.loads(installer.stdout.readline())["packages"]
            assert [item["id"] for item in changes] == [support, image]
            assert all(item["version"] == "2" and item["source"].endswith(catalog.name) for item in changes)
            assert not local.exists() and not dependency.exists()
            if action == "replace":
                # The site changes the archive after the SDK has resolved its checksum.
                with ZipFile(archive, "w") as other:
                    other.writestr("payload/support.txt", "replaced")
            if action == "resume":
                # The previous installation stopped while extracting a different archive.
                archive.write_bytes(original)
                temp = sdk / ".temp/PackageOperation01"
                (temp / "unzip/payload").mkdir(parents=True)
                (temp / "unzip/payload/extra").write_text("unexpected")
                (dependency.parent / ".installer/.installData").write_text(f"path={temp}\n")
            if action == "install":
                # If the installer resolves the request again, both packages will disappear.
                catalog.unlink()
            output, _ = installer.communicate(answer)
            events = [json.loads(line) for line in output.splitlines()]
            assert installer.returncode == 0
            if action in ("decline", "replace"):
                assert events[0] == {"license": terms}
            if action == "install":
                assert events[-1] == {"installed": True}
                assert dependency.read_text() == local.read_text() == "fixture"
                assert not (dependency.parent / "extra").exists()
                assert license_file.is_file()
            else:
                assert "error" in events[-1]
                assert not local.exists() and not dependency.exists()
                assert license_file.is_file() == (action in ("replace", "resume"))
    assert list_images("installed") == [{"id": image, "description": "Fixture", "installed": True}]


with tempfile.TemporaryDirectory() as directory:
    check(Path(directory).resolve())
print("SDK package plan, cancellation, license, archive verification and installation passed")
