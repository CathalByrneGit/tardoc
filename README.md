# tardoc

<!-- badges: start -->
[![R-CMD-check](https://github.com/CathalByrneGit/tardoc/actions/workflows/R-CMD-check.yaml/badge.svg)](https://github.com/CathalByrneGit/tardoc/actions/workflows/R-CMD-check.yaml)
[![lint](https://github.com/CathalByrneGit/tardoc/actions/workflows/lint.yaml/badge.svg)](https://github.com/CathalByrneGit/tardoc/actions/workflows/lint.yaml)
[![github-pages](https://github.com/CathalByrneGit/tardoc/actions/workflows/github-pages.yml/badge.svg)](https://cathalbyrnegit.github.io/tardoc/)
<!-- badges: end -->

Auto-generate documentation for any [targets](https://docs.ropensci.org/targets/)
pipeline. Point tardoc at your project and get structured markdown, a browsable
HTML viewer, and — optionally — a full analytics stack with SQL queries, semantic
search and an LLM chat interface.

```r
# install.packages("remotes")
remotes::install_github("CathalByrneGit/tardoc")

tardoc::document_targets(pkg_name = "My pipeline")
tardoc::view_tardoc()
```

> [!WARNING]
> **tardoc runs code from your project.** To document a pipeline it executes
> `_targets.R` (in a separate R process) and the top-level code of your `R/` files
> (in your own session), as `tar_source()` would. It never runs your targets and
> never changes your store or your files, but a top-level statement that reaches
> outside — a database connection, a request, a file write, `setwd()` — runs every
> time. Keep top-level code free of side effects.
> [Details](https://cathalbyrnegit.github.io/tardoc/get-started.html#sec:does-it-change-my-pipeline).

![The tardoc viewer showing an interactive targets pipeline dependency graph](man/figures/viewer-overview.png)

Nothing in that screenshot is hand-written: every page, badge and graph comes
from `_targets.R` and the roxygen comments in `R/`. It is the example pipeline in
[`inst/examples/station-monitoring`](https://github.com/CathalByrneGit/tardoc/tree/main/inst/examples/station-monitoring), published
on every push — open the
**[live demo](https://cathalbyrnegit.github.io/tardoc/example/)**.

## What you get

`document_targets()` writes one `.md` per target and per function, plus two
self-contained HTML files that open as `file://` — no server, no R on the
reader's side:

- **The viewer.** An interactive React Flow graph of the pipeline, a sidebar that
  stays usable at several hundred targets, fuzzy search, and a page per target and
  per function carrying status, timings, sizes, errors, per-branch detail, the
  critical path, a diff against the previous build, and function source *with its
  comments intact*.
- **Freshness, not just errors.** Every target reads `Up-to-date`, `Outdated`,
  `Errored` or `Not built`, so a target invalidated by an upstream change is
  visible before you run anything.
- **A WASM analytics page.** DuckDB in the browser, with no server: a SQL editor
  with autocomplete, BM25 search and recursive lineage queries over the
  pipeline. It also searches your notes and explores non-R code (Python, JavaScript, ...) in the browser.
  [Try it on the live example](https://cathalbyrnegit.github.io/tardoc/example/wasm_analytics.html).
- **`llms.txt`** at the project root, for pasting a pipeline into an LLM
  conversation.

Three optional layers go further: a live DuckDB server with semantic search, an
LLM chat tab, and the pipeline database as an MCP server for Claude Desktop and
Claude Code.

A store does not have to exist. `tar_manifest()` and `tar_network()` read
`_targets.R` alone, so a pipeline that has never been run documents fully — with
every target reading `Not built`, which is accurate rather than a gap.

## Where it fits

`targets` already draws the dependency graph (`tar_visnetwork()`, `tar_mermaid()`),
and tardoc does not replace those. It is for the pages around the graph: a page
for every target and function with its status, timings and source, your own notes
beside them, the history of builds, and SQL over all of it — as files you can
publish or send to someone who does not run R.

## Requirements and troubleshooting

tardoc is at 0.6.0, under development, and installs from GitHub rather than CRAN.
It needs `targets`; the optional layers need more (`duckdb` for the analytics
database, `ellmer` for chat) and download their DuckDB extensions the first time.

* **It does not touch your pipeline.** It reads the store with `targets`'
  read-only functions, never runs your targets, and writes only into its own
  `tardoc/` folder (plus an `llms.txt` it will not write over if you already have
  one). It does execute code, though: `_targets.R` (in a separate R process, as
  every `targets` command does) and the *top-level* code of your `R/` files (in
  your own session, as `tar_source()` would). Function bodies never run, but a
  top-level statement that reaches outside — opening a database connection, making
  a request, writing a file, changing options or the working directory — runs each
  time you document, so keep top-level code free of side effects. A test checks
  that your files are left unchanged and that this is what runs; the details are
  in [Get started](https://cathalbyrnegit.github.io/tardoc/get-started.html).
* **On Linux, `libglpk.so.40: cannot open shared object file`.** This comes from
  `igraph`, which `targets` itself depends on, when its binary package is
  installed without the system library it was built against. Install it and
  retry: `sudo apt-get install libglpk-dev` (Debian/Ubuntu).
* **On Windows,** the community-extension layers (`db_extensions = TRUE`,
  `code_languages`) are not tested: loading them ended the R session in CI. The
  viewer and the static analytics page are tested there.
* **A page that does not load** usually needs the CDN. The viewer and analytics
  pages fetch their libraries (React Flow, DuckDB-WASM) from jsDelivr and cdnjs,
  so they need a network connection the first time.

## Documentation

Full documentation is at
**[cathalbyrnegit.github.io/tardoc](https://cathalbyrnegit.github.io/tardoc/)**:

- [Get started](https://cathalbyrnegit.github.io/tardoc/get-started.html) —
  install, what gets written, and whether you need a store
- [The viewer](https://cathalbyrnegit.github.io/tardoc/viewer.html) — every page
  of it, and how the sidebar and graph behave at 420 targets
- [Selector guide](https://cathalbyrnegit.github.io/tardoc/selectors.html) — filter
  the graph the way you would in dbt: `clean+`, `+report`, `ingest_*`
- [Analytics, chat and MCP](https://cathalbyrnegit.github.io/tardoc/analytics.html)
  — SQL, semantic search, the chat tab, the MCP server
- [Publishing](https://cathalbyrnegit.github.io/tardoc/publishing.html) —
  regenerating the docs in CI so they cannot drift
- [Manual](https://cathalbyrnegit.github.io/tardoc/manual.html) — every exported
  function
- [Examples](https://cathalbyrnegit.github.io/tardoc/examples.html) — three
  worked examples, run when the site is built: documenting a pipeline from
  scratch, reading a run's critical path, and finding a pipeline's groups
- [Design notes](https://cathalbyrnegit.github.io/tardoc/notes/) — why the graph
  is React Flow, how Quack remote access works, and what it would take to publish
  a whole targets project to the browser

## Licence

MIT. See [LICENSE](https://github.com/CathalByrneGit/tardoc/blob/main/LICENSE).
