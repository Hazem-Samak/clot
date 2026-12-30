# Clot website

[GitHub Pages](https://hazem-samak.github.io/clot/) serves the root of
`gh-pages`. The editable source is `main:site`. The site uses HTML and CSS,
local OpenMono fonts and synthetic screenshots. Preserve the OFL, keyboard
navigation, mobile layout, appearance selector and reduced-motion behavior.
Keep the page free of scripts, trackers, private screenshots and external
resources. Link to [setup](../docs/getting-started.md) for installation.

## Validate

From the project root, run `python3 site/check.py` and `python3 docs/check-links.py`.
The Site workflow validates PRs and pushes to main. Check internal anchors,
local assets and repository links whenever moving a guide.

## Publish with approval

Fetch `main` and `gh-pages`, then compare `origin/main:site` with
`origin/gh-pages^{tree}`. If different, inspect the diff, validate the
reviewed main revision, then publish that exact subtree as a new commit
whose parent is the current Pages tip. Use a normal fast-forward push.
A concurrent update should stop deployment for review.

Verify the Pages build commit and the served HTML, CSS and assets. If a
rollback is needed, publish a previous known-good site tree as another
commit on the same branch.
