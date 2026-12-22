# tardoc 0.6.0

tardoc is under active development and is installed from GitHub, not CRAN. This
entry summarises what the package does today and what is known to be rough.

## The viewer

* `document_targets()` writes a markdown page per target and per function and a
  self-contained `viewer.html`: an interactive pipeline graph, a page per target
  and function, and a search box.
* Target pages open with a status header (up to date, outdated, errored, not
  built; last built, runtime, size, branches, the first line of an error).
  Function pages show the function's source with its comments, and how many
  targets use it. Functions are drawn as triangles on a rail above the
  pipeline, each just left of the first target that calls it, with a dotted line
  to its users and "used by N" beneath; showing them does not move the targets.
  A legend sits under every graph.
* The graph filters with dbt-style selectors (`clean+`, `+report`, `2+model`,
  `ingest_*`), focuses on a node's neighbourhood, groups large pipelines by file,
  highlights the critical path, and shows what changed since the last build.
* A pipeline that has never been run documents fully: `tar_manifest()` and
  `tar_network()` need only `_targets.R`.
* `reports = TRUE` publishes the HTML a file target produced and links it from
  the target's page.
* The viewer works on a phone.

## Analytics

* `wasm_analytics.html` is DuckDB in the browser with no server: a SQL editor
  with DuckDB-aware autocomplete and query history, BM25 search, recursive
  upstream/downstream queries, and quick queries. It also searches your notes
  and, when `code_languages` is set, explores non-R code, using the `markdown`
  and `sitting_duck` DuckDB extensions running in the browser.
* `view_tardoc_db()` serves the same database live over Quack, with semantic
  search (the `subtoken` extension; the model ships inside it, so nothing is
  downloaded), the chat tab and an MCP server. Semantic search combines meaning
  and keyword matches, hides generated duplicates and returns nothing for a
  question that matches nothing.

## Opt-ins

* `code_dirs` says where function code lives when it is not `R/`.
* `code_languages = c("python", ...)` documents functions in other languages
  with tree-sitter (the `sitting_duck` extension).
* `db_extensions = TRUE` builds the embedding, notes-search and MCP layers.
* `run_r_code = FALSE` (the default) reads your `R/` files without running them:
  tardoc evaluates only their `name <- function(...)` definitions, so none of
  their top-level code runs in your session (it still runs in the separate
  process where `_targets.R` calls `tar_source()`, as for any `targets` command).
  `run_r_code = TRUE` sources them instead, to document objects built by a call.
  Roxygen `@eval`, `@evalRd` and `@evalNamespace` tags are skipped unless
  `run_r_code = TRUE`, and objects built by a call (a factory, a decorator) are
  not documented by default.
* `previews = TRUE` adds a summary of what each built target holds to the viewer
  and the target's page: class, dimensions, column names and types, and the first
  five rows with each cell cut short. Other values get what suits them: a model
  its formula, fit and coefficients, a test its statistic and p-value, a plot its
  layers and labels (never drawn), a series its span, a vector its range, and
  anything else the first lines of `str()`. It is the one feature that opens stored
  objects (read-only), so it is off by default, skips anything over
  `preview_max_mb` (10 MB) and file, branched and remote targets, and the rows it
  shows are published with the site.
* `llm = TRUE` writes missing descriptions and function explanations; they are
  cached, so a plain rerun keeps them.

## Known limitations

* The community-extension layers (`subtoken`, `markdown`, `sitting_duck`) are
  tested on Linux and macOS but not on Windows, where loading them ended the R
  session in CI.
* The browser features need a DuckDB-WASM prerelease (`1.33.1-dev129.0`), pinned
  exactly; no stable build carries the DuckDB 2.0 engine yet.
* Semantic search, live Quack queries, chat and MCP need a running R process, so
  they cannot run on a static site.
* On Linux, `igraph` (a dependency of `targets`) needs the system library
  `libglpk`; see the README.

## Fixes

* Non-ASCII text is kept intact in non-UTF-8 locales.
* The server analytics page's script never ran (a mis-escaped `type` attribute),
  and its search and lineage queries mishandled quotes. Both analytics pages now
  share one editor, result table and set of fixes.
* Opening a function from the graph's inspect panel opens its function page.
