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

No, and a test checks it: it hashes every file in a project before and after
`document_targets()` and fails if anything outside tardoc's own output changed.

**What it reads.** `tar_manifest()`, `tar_network()`, `tar_outdated()`,
`tar_meta()` and `tar_progress()` — the read-only ones. It never calls
`tar_make()`, `tar_destroy()`, `tar_prune()`, `tar_delete()` or anything else that
writes to the store, so the store, your code and your data are left exactly as
they were. A project with no store does not get one.

**What it writes.** Only inside the docs folder (`tardoc/` by default), plus
`llms.txt` in the project root. That `llms.txt` is the one exception to "inside
the docs folder", so it is guarded: if a file with that name is already there and
tardoc did not write it, tardoc leaves it alone and writes its own to
`tardoc/llms.txt` instead. It deletes only what it made itself — its database,
and a `reports/` folder that carries tardoc's own marker file.

**What it runs.** It does not run your targets. It does execute code, though,
and you should know which: `_targets.R` (as every `targets` command does), and the
top-level code of the files in `R/`, because reading a function's documentation
means sourcing the file. That is the same code `tar_source()` runs when you run
the pipeline, so a file that is safe to `tar_source()` is safe here. If you
would not want a file's top-level code to run when you only wanted to *look* at
your pipeline, keep side effects inside functions.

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
session instead. See the [webR note](notes/webr-feasibility.html).

## Where next

- [The viewer](viewer.html) — what every page shows, and how the sidebar and
  graph behave on a pipeline of several hundred targets.
- [Analytics, chat and MCP](analytics.html) — SQL, semantic search, an LLM chat
  tab, and the database as an MCP server.
- [Publishing](publishing.html) — regenerating the docs in CI so they cannot
  drift from the pipeline.
