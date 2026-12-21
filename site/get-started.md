---
title: Get started
---

## Install

```r
# install.packages("remotes")
remotes::install_github("CathalByrneGit/tardoc")
```

Nothing beyond `targets` and a handful of pure-R packages is needed for the
documentation itself. The analytics tiers are opt-in and their packages live in
`Suggests`.

## One command

From the root of a `targets` project:

```r
tardoc::document_targets(pkg_name = "My pipeline")
tardoc::view_tardoc()
```

That writes the markdown, the self-contained [viewer](viewer.html) and the WASM
analytics page, then opens the viewer as `file://`. No server, no build step.

Useful arguments:

| Argument | Default | Description |
|---|---|---|
| `project_path` | `"."` | Targets project root |
| `site_dir` | `"tardoc"` | Output subfolder |
| `pkg_name` | `"targets docs"` | Title in viewer headers |
| `pkg_desc` | `""` | Description for `llms.txt` |
| `repo_url` | `NULL` | Repo base URL for source links, e.g. `"https://github.com/user/repo/blob/main/"` |
| `group_by` | `"auto"` | Grouping signal for the graph — see [Grouping the graph](viewer.html#sec:grouping-the-graph) |
| `reports` | `FALSE` | Publish what file targets produced — a rendered report — and link it from the target's page. See [Publishing](publishing.html#sec:publishing-reports) |
| `code_dirs` | `NULL` | Where your function code lives, if not `R/` — see below |
| `code_languages` | `NULL` | Also document functions written in other languages, e.g. `c("python", "javascript")` — opt-in, see below |
| `check_outdated` | `TRUE` | Run `tar_outdated()` for freshness status |
| `llm` | `FALSE` | Auto-generate missing descriptions and function explanations |
| `llm_refresh` | `FALSE` | With `llm = TRUE`, regenerate everything instead of keeping earlier results |

The full argument list, for every exported function, is on the
[manual page](manual.html).

## Which files it reads

Function code is read from the places `_targets.R` loads it from: tardoc looks
at your `tar_source()` calls, so `tar_source("code")` or
`tar_source(c("src", "helpers.R"))` is enough, and with none it uses `R/`.
Directories are searched recursively, and only `.R` and `.r` files are read.
Only literal paths are understood — `tar_source(Sys.getenv("X"))` is skipped, and
`_targets.R` is parsed, never run.

To say it explicitly, or when `_targets.R` does not call `tar_source()`:

```r
document_targets(code_dirs = c("analysis/functions", "analysis/helpers.R"))
```

### Code in other languages

A pipeline that shells out to Python, or calls a JavaScript or Go helper, has
functions tardoc would otherwise never see. Opt in by naming the languages and
pointing `code_dirs` at the folders (`tar_source()` only loads R, so it will not
list them):

```r
document_targets(code_dirs = c("R", "scripts"),
                 code_languages = c("python", "javascript"))
```

The files of those languages are parsed with tree-sitter — the `sitting_duck`
DuckDB extension, installed on first use, so it needs the `duckdb` package and a
network connection once. Each top-level function and method gets a page in the
**Functions** tab with the comment block above it (or the docstring inside it)
and its source, and appears in search, the analytics tables and the
documentation coverage. Python methods are named `Class.method`; a name already
taken by an R function, or by the same name in another file, is prefixed with
its file (`etl.clean`). Functions nested inside another function are left out.

They are *not* linked to targets, because targets only ever call R — that link
is how R functions get their triangle on the graph — and the LLM explanations
(`llm = TRUE`) cover R functions only. Supported: python, ruby, bash,
javascript, typescript, tsx, java, c, cpp, csharp, go, rust, php, kotlin, swift,
dart, zig and lua. If the extension cannot be installed the run says so and
carries on with R alone.

Reading a function's roxygen docs runs the file once (roxygen2 builds an
environment by sourcing it), so top-level code in those files executes during
`document_targets()`. Keep side effects out of them, as you would for
`tar_source()` anyway.

## What it writes

```
my_project/
├── llms.txt
└── tardoc/
    ├── viewer.html              self-contained, opens as file://
    ├── wasm_analytics.html      self-contained, opens as file://
    ├── analytics.html           tier 3 shell, needs view_tardoc_db()
    ├── search_index.json
    ├── tardoc_analytics.json
    ├── history.json             one snapshot per build, for the run diff
    ├── targets/
    │   └── clean_data.md        one .md per target
    ├── functions/
    │   └── clean_raw.md         one .md per function
    └── notes/
        ├── index.md                 yours — the home-page overview
        ├── targets/clean_data.md    yours — never overwritten
        └── functions/clean_raw.md
```

`tardoc.duckdb` is not in that list. `document_targets()` does not build it —
[`view_tardoc_db()`](analytics.html) does, on first call.

Two conventions protect your own writing:

- **Notes.** Stub files appear under `tardoc/notes/` on the first run and are
  never touched again. Edit them freely; they are embedded into the viewer on
  the next run.
- **Markers.** Generated content sits between `<!-- tardoc:generated -->`
  markers in the `.md` files. Anything you write outside them survives a re-run.

## Does it change my pipeline?

> **⚠️ Warning: tardoc has to run your `_targets.R`.** If that file calls
> `tar_source()`, the top-level code of your `R/` files runs too (see *What it
> runs* below). A top-level statement that reaches outside — a database connection,
> a request, a file write, `setwd()` — runs every time you document. tardoc never
> runs your targets and never changes your store or files.

No, and a test checks it: it hashes every file in a project before and after
`document_targets()` and fails if anything outside tardoc's own output changed.

**What it reads.** `tar_manifest()`, `tar_network()`, `tar_outdated()`,
`tar_meta()` and `tar_progress()` — the read-only ones. It does not open any
stored object, unless you ask: `previews = TRUE` reads each built target's value
(with `tar_read_raw()`, read-only) to show its class, dimensions, column names
and first rows in the viewer. It skips objects over `preview_max_mb` (10 MB by
default), file, branched and remote targets, and cuts every cell short — but the
rows it shows end up in the published site, so turn it on only for data you are
happy to share. It never calls
`tar_make()`, `tar_destroy()`, `tar_prune()`, `tar_delete()` or anything else that
writes to the store, so the store, your code and your data are left exactly as
they were. A project with no store does not get one.

**What it writes.** Only inside the docs folder (`tardoc/` by default), plus
`llms.txt` in the project root. That `llms.txt` is the one exception to "inside
the docs folder", so it is guarded: if a file with that name is already there and
tardoc did not write it, tardoc leaves it alone and writes its own to
`tardoc/llms.txt` instead. It deletes only what it made itself — its database,
and a `reports/` folder that carries tardoc's own marker file.

**What it runs.** It does not run your targets. It does run `_targets.R`, and you
should know exactly what that means:

- **`_targets.R` runs in a separate R process**, as it does for every `targets`
  command (tardoc asks `targets` for the manifest, the network and, if you ask for
  freshness, the outdated targets, and each of those evaluates the file). What it
  does cannot change your session.
- **If `_targets.R` calls `tar_source()`, your `R/` files' top-level code runs
  there** — a database connection, a download, a file write, `setwd()`, all of it,
  once per `targets` command. This is `targets` working as designed and has nothing
  to do with tardoc; it happens whenever you run `tar_manifest()`,
  `tar_visnetwork()` or the pipeline itself. A function that is only *defined*
  never runs: `fetch <- function() download(...)` is harmless.
- **tardoc itself only reads your `R/` files.** To write a function's page it
  evaluates just the file's `name <- function(...)` definitions, which creates the
  function and never runs its body, its default arguments, or any other statement
  in the file. So nothing in `R/` runs in *your own session*, and nothing runs a
  second time because of tardoc. Roxygen's `@eval` tags, which run code by design,
  are skipped.

Two consequences. First, keep side effects out of top-level code, as `targets`
recommends anyway: a file that is safe to `tar_source()` is safe here. Second,
reading has a cost: an object built by a *call* rather than written as
`name <- function(...)` — a function factory, a decorator — is not documented,
because nothing builds it. If you need those documented, pass
`run_r_code = TRUE`: tardoc then sources each `R/` file in your own session, which
runs its top-level code there, so `options()`, `setwd()` and loaded packages
persist afterwards.

**What it sends off your machine.** By default, nothing: the pages are written
locally. Two opt-in features send content to a service you choose. `llm = TRUE`
sends each target's command and each function's source to the LLM provider you
configure, to write descriptions and explanations; and the chat tab of
`view_tardoc_db(llm_chat = ...)` sends your questions, and the results of the
queries the model runs, to the provider behind the `Chat` object you pass. If
your code is private, check what that provider does with it, or use a local model.
The generated pages also load their libraries (React Flow, DuckDB-WASM, and the
SQL editor) from public CDNs when opened, and the optional DuckDB extensions are
downloaded from DuckDB's repository the first time you use them.

**Which docs folder.** Pick a folder of its own. The default `tardoc/` is one;
pointing `site_dir` at a folder that already holds other work means tardoc's
`targets/` and `functions/` pages share it.

`llms.txt` is written at the project root following
[llmstxt.org](https://llmstxt.org) — paste it into any LLM conversation for
pipeline context with no indexing step.

## Does a store need to exist?

No. `tar_manifest()` and `tar_network()` only require `_targets.R`, so the full
documentation can be generated from a pipeline that has never been run.

If a store is present, build status and timestamps appear on target pages.
Without one every target reads `Not built`, which is accurate rather than a gap.

`tar_outdated()` re-hashes files and dependencies, so on a large pipeline it
costs a few seconds. Pass `document_targets(check_outdated = FALSE)` to skip it;
status then falls back to reporting errors only.

A dynamically branched target is a special case worth knowing about: its own
metadata row carries no build time — only its branches do — and its errors live
on the branch rows too. tardoc reads the branches, so a branched target that has
run reports `Up-to-date`, and one with a failed branch reports `Errored` rather
than hiding it.

## Dependencies

Always required (`Imports`): `targets`, `dplyr`, `purrr`, `roxygen2`, `Rd2md`,
`jsonlite`, `rlang`, `withr`.

Optional (`Suggests`):

| Package | When needed |
|---|---|
| `duckdb`, `DBI` | Server analytics and `tardoc.duckdb` generation |
| `callr` | Reading `_targets.R` in a subprocess; the background Quack and MCP servers |
| `httpuv` | The local HTML server behind the server analytics viewer |
| `ellmer` | `llm = TRUE` at documentation time, or the chat tab |

`callr` is a suggestion rather than an import on purpose: where no R subprocess
can be spawned — webR, for instance — tardoc reads the pipeline in the current
session instead.

## Where next

- [The viewer](viewer.html) — what every page shows, and how the sidebar and
  graph behave on a pipeline of several hundred targets.
- [Analytics, chat and MCP](analytics.html) — SQL, semantic search, an LLM chat
  tab, and the database as an MCP server.
- [Publishing](publishing.html) — regenerating the docs in CI so they cannot
  drift from the pipeline.
