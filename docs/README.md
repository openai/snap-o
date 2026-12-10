# Documentation sources

The Markdown files in this directory generate the public [Snap-O documentation](https://openai.github.io/snap-o/).
Edit these sources instead of editing HTML on `gh-pages`.

## Build and preview

Use Python 3.11 or later and run the following commands from the repository root.

```bash
python3 -m venv docs/.venv
docs/.venv/bin/python -m pip install -r docs/requirements.txt
docs/.venv/bin/mkdocs build --strict
docs/.venv/bin/mkdocs serve
```

Open [localhost:8000/snap-o/](http://localhost:8000/snap-o/). MkDocs reloads the preview when pages, templates, or assets change.
Restart `mkdocs serve` after editing `docs/hooks.py`.
`mkdocs build --strict` writes the site to `site/` and fails on broken Markdown links or anchors.

Run the documentation tests with:

```bash
docs/.venv/bin/python -m unittest discover -s docs/tests -v
```

## Publishing

The [docs workflow](../.github/workflows/docs.yml) tests and builds changes on `main`.
GitHub Pages serves `gh-pages`. To publish, build from the merged commit and update `gh-pages`
with the contents of `site/`, including `.nojekyll`. Preserve `appcast.xml` when publishing docs alone.

## Writing pages

Each page starts with YAML metadata between `---` lines. This sets its layout, browser title, description, styles, and breadcrumbs.
Add new pages to `nav` in the root `mkdocs.yml`. Its `exclude_docs` setting keeps this README, build dependencies, and tests out of the site.

Use ordinary Markdown for headings, paragraphs, links, lists, and tables.
Use one `#` heading for the page title and `##` headings for its main sections.
The build generates the section layout and navigation from those headings.

Preserve explicit section IDs so existing links keep working:

```markdown
## Add the Network library {#install data-step="1"}
```

`data-step` supplies an optional step number. `data-nav` supplies a shorter navigation label when needed.
Link to other source files, such as `network-intercept.md#first-request`; the build changes these to HTML links.
Use full GitHub URLs when linking to repository files outside `docs/`.
Breadcrumbs in YAML metadata use the output path, such as `network-inspector.html`.

Code blocks use a language, an optional caption, and optional highlighted line numbers:

````markdown
``` { .kotlin title="app/build.gradle.kts" data-emphasis-lines="2,3" }
dependencies {
    debugImplementation(libs.snapo.network.okhttp3)
    releaseImplementation(libs.snapo.network.okhttp3.noop)
}
```
````

The build adds copy buttons and syntax-highlighting markup. Code examples are not executed during the build.
Long lines wrap on narrow screens. The copy button keeps the original line breaks.

Expandable sections use `<details markdown="1">` and `<summary>` around Markdown content.
Dependency tabs use small HTML wrappers around Markdown blocks:

```html
<div class="dependency-tabs" data-label="Dependency format" markdown="1">
<div id="example-catalog-panel" data-tab="Version catalog" markdown="1">

Markdown content for the first tab.

</div>
<div id="example-direct-panel" data-tab="Direct dependency" markdown="1">

Markdown content for the second tab.

</div>
</div>
```

The first tab is selected initially. Keep panel IDs unique and stable.
The build generates the tab buttons, accessibility attributes, and keyboard navigation targets.

## Theme

`mkdocs.yml` configures the build. The Jinja templates in `docs/theme/` use styles, scripts, and images from `docs/assets/`.
`docs/hooks.py` turns Markdown into page sections, navigation, code blocks with copy buttons, and dependency tabs.

The `on_env` hook adds a content hash to local asset URLs so browsers can reuse unchanged files.
It renders `index.css` and `orbit.js` before the HTML. Changing the sky image also changes the stylesheet URL.

- In HTML templates, use `{{ asset('theme.css')|url }}`.
- In `assets/index.css` and `assets/orbit.js`, use relative paths such as `{{ asset('space-sky.webp') }}`.

`assets/theme.css` and `assets/index.css` style the homepage. Guides use `assets/guide.css` and their page styles.
The same section headings supply the desktop navigation and the collapsible “On this page” list.
A guide can include a `preview` with a full screenshot, a narrow crop, image dimensions, and alternative text.
See `network-inspector.md` for an example. Both sizes link to the full screenshot.

Set `setup` to `install`, `network`, `capture`, or `tweaks` to show “Set up with Codex”.
`theme/setup.html` defines the dialog. `assets/setup.js` contains the prompts and selects the initial one.
Guides with this button use `guide_links` to link to key sections by ID.

### Homepage artwork

The homepage loads `space-robot.webp` first. `assets/orbit.js` hides it when the first 3D frame is ready.
Guides use the smaller image and `assets/robot.js` without loading the 3D scene.

Keep the files in `assets/scene/` together. MkDocs builds the site without a separate JavaScript toolchain.

- `renderer.mjs` bundles Three.js r185, its glTF loader, and the robot’s procedural shapes.
  Keep `THREE-LICENSE.txt` with this module.
- `snap-o.glb.gz` contains the gzip-compressed model. The scene’s `contactView` and `contactOffsets`
  locate the baked shading for each mesh, including the procedural parts.
- `pose.json` sets the joint angles and camera framing. Its silhouette points bound the robot during the flip.
  Recalculate the framing and points if you change the model, pose, or orbit.

`assets/planet.js` draws the visible part of the planet over a fixed sky at up to 30 frames per second.
The robot and planet pause when hidden or outside the viewport. Reduced motion, data saving, and graphics
failures use still images. Check both the animated and still artwork on desktop and mobile after changes.

`assets/icons/LICENSE.txt` covers the Lucide icons. The GitHub mark includes its license in the SVG.
