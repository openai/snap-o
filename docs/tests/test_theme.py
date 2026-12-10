"""Check Snap-O's theme integration with MkDocs."""

import gzip
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import struct
import tempfile
from types import SimpleNamespace
import unittest
from urllib.parse import unquote, urlsplit

from bs4 import BeautifulSoup
import markdown
from mkdocs.commands.build import build
from mkdocs.config import load_config

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("docs_hooks", ROOT / "docs/hooks.py")
hooks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hooks)


class DocumentationThemeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory()
        cls.output = Path(cls.directory.name)
        config = load_config(str(ROOT / "mkdocs.yml"), site_dir=str(cls.output), strict=True)
        build(config)
        cls.pages = {p.name: BeautifulSoup(p.read_text(), "html.parser") for p in cls.output.glob("*.html")}

    @classmethod
    def tearDownClass(cls):
        cls.directory.cleanup()

    def test_public_urls_and_excluded_sources(self):
        expected = {"index", "network-inspector", "network-intercept", "tweaks", "tweaks-protocol", "usage", "screen-capture", "plugins"}
        self.assertEqual(expected, {Path(name).stem for name in self.pages})
        self.assertTrue((self.output / ".nojekyll").is_file())
        for name in ("appcast.xml", "hooks.py", "requirements.txt", "README.html", "tests", ".venv"):
            self.assertFalse((self.output / name).exists(), name)

    def test_legacy_usage_redirect(self):
        soup = self.pages["usage.html"]
        redirect = soup.find("meta", attrs={"http-equiv": "refresh"})
        self.assertIsNotNone(redirect)
        self.assertEqual("0; url=screen-capture.html", redirect["content"])
        self.assertEqual("screen-capture.html", soup.find("link", rel="canonical")["href"])
        self.assertEqual("screen-capture.html", soup.find("a")["href"])

    def test_homepage_actions_and_guides(self):
        home = self.pages["index.html"]
        self.assertIsNone(home.find("meta", attrs={"name": "robots"}))
        self.assertEqual("assets/banner.webp", home.select_one('[property="og:image"]')["content"])
        self.assertEqual(
            "https://github.com/openai/snap-o/releases/latest/download/Snap-O.dmg",
            home.select_one(".cta .primary")["href"],
        )
        repository = home.select_one(".repo-link")
        self.assertEqual("https://github.com/openai/snap-o", repository["href"])
        self.assertIn("GitHub", repository["aria-label"])
        self.assertEqual(
            {
                "network-inspector": "network-inspector.html",
                "screen-capture": "screen-capture.html",
                "tweaks": "tweaks.html",
                "custom-tools": "plugins.html",
            },
            {s["id"]: s.select_one(".section-link")["href"] for s in home.select(".product-section")},
        )

    def test_homepage_scene(self):
        home = self.pages["index.html"]
        self.assertIsNotNone(home.select_one(".robot-flight[disabled] img[fetchpriority=high]"))
        self.assertIsNotNone(home.select_one('script[type="module"][src^="assets/orbit.js?"]'))
        assets = self.output / "assets"
        for name in ("space-planet.webp", "scene/renderer.mjs", "scene/THREE-LICENSE.txt"):
            self.assertTrue((assets / name).is_file(), name)

        # The pose and baked shading must match the model shipped by MkDocs.
        scene = assets / "scene"
        pose = json.loads((scene / "pose.json").read_text())
        model = gzip.decompress((scene / "snap-o.glb.gz").read_bytes())
        magic, version, length, size, chunk = struct.unpack_from("<4sIII4s", model)
        self.assertEqual((b"glTF", 2, len(model), b"JSON"), (magic, version, length, chunk))
        gltf = json.loads(model[20:20 + size])
        joints = {node.get("extras", {}).get("pose_joint") for node in gltf["nodes"]}
        self.assertEqual(joints - {None}, set(pose["joints"]))
        extras = gltf["scenes"][gltf.get("scene", 0)]["extras"]
        contact = gltf["bufferViews"][extras["contactView"]]
        self.assertLess(max(extras["contactOffsets"].values()), contact["byteLength"])

    def test_setup_dialog_entry_points(self):
        defaults = {
            "index.html": "install",
            "network-inspector.html": "network",
            "screen-capture.html": "capture",
            "tweaks.html": "tweaks",
        }
        for name, page in self.pages.items():
            with self.subTest(page=name):
                button = page.select_one("[data-setup]")
                dialog = page.select_one("dialog#setup")
                if name not in defaults:
                    self.assertIsNone(button)
                    self.assertIsNone(dialog)
                    continue
                self.assertEqual(defaults[name], button["data-setup"])
                self.assertEqual("dialog", button["aria-haspopup"])
                self.assertTrue(button.has_attr("hidden"))
                self.assertEqual(list(defaults.values()), [o["value"] for o in dialog.select("option")])
                self.assertIsNotNone(dialog.select_one('[role="status"]'))
                self.assertIsNotNone(page.select_one('script[src^="assets/setup.js?"]'))

    def test_guide_navigation_and_previews(self):
        previews = {"network-inspector.html", "network-intercept.html", "tweaks.html"}
        for name, page in self.pages.items():
            if not page.select_one(".page-guide"):
                continue
            with self.subTest(page=name):
                anchors = ["#" + section["id"] for section in page.select(".guide-section")]
                self.assertEqual(anchors, [a["href"] for a in page.select(".guide-contents a")])
                self.assertEqual(anchors, [a["href"] for a in page.select(".quick-jump a")])
                if name in previews:
                    link = page.select_one("a.tool-preview")
                    self.assertEqual(link["href"], link.img["src"])
                    self.assertTrue(link.img["alt"])
                    self.assertNotEqual(link.img["src"], link.source["srcset"])
                for link in page.select(".back-link[href], .back-link a"):
                    self.assertFalse(urlsplit(link["href"]).query)
                self.assertIsNone(page.select_one('script[src^="assets/orbit.js"]'))

    def test_nested_asset_versions(self):
        assets = self.output / "assets"
        references = {
            "index.css": ("space-sky.webp", "space-planet.webp", "icons/mark-github.svg"),
            "orbit.js": ("./scene/renderer.mjs", "./scene/snap-o.glb.gz", "./scene/pose.json"),
        }
        for name, paths in references.items():
            content = (assets / name).read_text()
            for path in paths:
                with self.subTest(source=name, asset=path):
                    digest = sha256((assets / path).read_bytes()).hexdigest()[:16]
                    self.assertIn(f'"{path}?v={digest}"', content)

    def test_template_links_and_tab_targets(self):
        # MkDocs validates Markdown links; this covers links and IDs added by the theme.
        for name, soup in self.pages.items():
            with self.subTest(page=name):
                ids = [node["id"] for node in soup.select("[id]")]
                self.assertEqual(len(ids), len(set(ids)), "duplicate IDs")
                for node in soup.select("[href], [src], source[srcset]"):
                    for attribute in ("href", "src", "srcset"):
                        if not node.has_attr(attribute):
                            continue
                        url = urlsplit(node[attribute])
                        if url.scheme or url.netloc:
                            continue
                        target = self.output / unquote(url.path or name)
                        self.assertTrue(target.is_file(), (name, node[attribute]))
                        if url.path.startswith("assets/"):
                            digest = sha256(target.read_bytes()).hexdigest()[:16]
                            self.assertEqual(f"v={digest}", url.query, node[attribute])
                        if url.fragment and target.suffix == ".html":
                            self.assertIsNotNone(self.pages[target.name].find(id=unquote(url.fragment)), node[attribute])
                for node in soup.select("[aria-controls], [aria-labelledby]"):
                    for attribute in ("aria-controls", "aria-labelledby"):
                        for identifier in node.get(attribute, "").split():
                            self.assertIn(identifier, ids)

    def test_nested_code_tabs_and_escaping(self):
        body = '''# Example

A short introduction.

## Dependencies {#install data-step="2" data-nav="Install"}

<details markdown="1">
<summary>OkHttp</summary>

<div class="dependency-tabs" data-label="Dependency format" markdown="1">
<div id="example-catalog-panel" data-tab="Version catalog" markdown="1">

``` { .kotlin title="app/build.gradle.kts" data-emphasis-lines="2" }
val x = "<tag>&value"
val y = 2
```

</div>
<div id="example-direct-panel" data-tab="Direct dependency" markdown="1">

Direct dependency content.

</div>
</div>
</details>
'''
        page = SimpleNamespace(
            content=markdown.markdown(body, extensions=["extra", "toc"]),
            meta={"layout": "guide"}, file=SimpleNamespace(src_uri="example.md"),
        )
        context = hooks.on_page_context({}, page, None, None)
        section = context["sections"][0]
        self.assertEqual(("install", "2", "Install"), (section["id"], section["step"], section["nav"]))
        soup = BeautifulSoup(section["body"], "html.parser")
        code = soup.select_one("details .code-block code")
        self.assertEqual('val x = "<tag>&value"\nval y = 2', code.get_text())
        self.assertIsNone(code.find("tag"))
        self.assertEqual("2", code["data-emphasis-lines"])
        self.assertEqual("app/build.gradle.kts", soup.select_one(".code-head span").get_text())
        self.assertEqual("example-catalog-panel", soup.select_one('[role="tab"][aria-selected="true"]')["aria-controls"])
        self.assertTrue(soup.find(id="example-direct-panel").has_attr("hidden"))


if __name__ == "__main__":
    unittest.main()
