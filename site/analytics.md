---
title: Analytics, chat and MCP
---

Three optional layers sit on top of the documentation, each answering a question
the static viewer cannot: *query the pipeline*, *ask it in English*, *hand it to
an agent*. They share one artifact — `tardoc/tardoc.duckdb` — which
`document_targets()` does **not** build; `view_tardoc_db()` does, on its first
call.

| Layer | How | Server? | Extra packages |
|---|---|---|---|
| WASM analytics | `view_wasm_analytics()` | No — `file://` | None (CDN) |
| Server analytics | `view_tardoc_db()` | Yes | duckdb, callr, DBI, httpuv |
| LLM chat | `view_tardoc_db(llm_chat = ...)` | Yes | + ellmer |
| MCP | `serve_tardoc_mcp()` | Yes | duckdb, callr |

## WASM analytics — no server

**Try it now:** the [live example](example/wasm_analytics.html) is this page, running
in your browser on the example pipeline — nothing to install. The documentation
viewer links to it from its sidebar (**SQL analytics**), and it links back.

```r
tardoc::view_wasm_analytics()
```

Opens `tardoc/wasm_analytics.html`: a self-contained file that embeds all pipeline
data and loads
[DuckDB WASM](https://duckdb.org/docs/api/wasm/overview.html) from CDN. It opens
as `file://` with no R process and nothing installed on the reader's side, which
makes it the right choice for sharing with people who do not have R, for static
hosting, and for CI-generated documentation.

What it adds over the static viewer:

- **A SQL editor with autocomplete** against the `targets`, `functions` and `edges`
  tables — see [The SQL editor](#sec:the-sql-editor)
- **BM25 full-text search**, scoring by relevance rather than fuzzy matching
- **Recursive lineage queries** — upstream or downstream at any depth
- **Pre-built queries** — status summary, errored targets, most connected,
  missing descriptions, function usage

```sql
-- Both of these work in the editor:
targets %>% filter(status == "errored") %>% select(name, command, last_built)

WITH RECURSIVE up AS (
  SELECT from_target name, 1 depth FROM edges WHERE to_target = 'report'
  UNION ALL
  SELECT e.from_target, u.depth+1 FROM edges e JOIN up u ON e.to_target = u.name
)
SELECT DISTINCT name, depth FROM up ORDER BY depth, name
```

The page shows a **Snapshot** banner, because the data was embedded at
`document_targets()` time. Re-run to update it.

### Notes and code, searched in the browser

Two of the opt-ins also run **inside the static page**, because the DuckDB
extensions they use have browser builds. When `document_targets()` has notes or
non-R code to show, it embeds their text in the page (capped at 1.5 MB of
markdown and 0.5 MB of code, keeping your own notes first), and the browser
loads the extensions to parse it. The header shows a chip — `markdown +
sitting_duck` — for whichever loaded.

- **Notes and pages (`markdown`).** Every heading of your notes and of the
  function pages becomes a row in a `doc_sections` table with a full-text index,
  and **BM25 Search** covers your notes as well as the targets and functions.
  On the [live example](example/wasm_analytics.html), searching for `imputing`
  finds the note that explains why `clean` drops readings rather than fixing
  them — a word that appears in no description.
- **Code in other languages (`code_languages`, `sitting_duck`).** Functions and
  the calls inside them, parsed with tree-sitter, land in `code_functions` and
  `code_calls`. Two quick queries appear: **Functions in code** and **What each
  calls**. The example's Python and JavaScript helpers show up there, and as
  pages in the viewer.

![The static analytics page with the markdown and sitting_duck chips in the header and a query joining code_calls to code_functions, showing what each Python and JavaScript function calls](man/figures/analytics-wasm-code.png)

![A full-text search on the static page for a word that only appears in a note, returning the note's section](man/figures/analytics-wasm-notes.png)

If a browser cannot load an extension, its tables are simply absent and the rest
of the page works as before.

#### What runs where

| Opt-in | Where it runs | On the live example |
|---|---|---|
| Notes search (`markdown`) | Static page: in the browser. Server: in the database | Yes |
| Non-R code (`code_languages`, `sitting_duck`) | Build time (function pages) and in the browser (code explorer) | Yes |
| Semantic search (`subtoken`) | The local server only | No — see below |
| Live Quack queries, chat, MCP | The local server (`view_tardoc_db()`) | No — they need a running process |

`subtoken` has no browser build, so the embedding step cannot run in a page; and
a static site has no process to attach to. Those three are shown here as
screenshots of the server tier instead — run
`view_tardoc_db(db_extensions = TRUE)` to use them.

The browser features need DuckDB-WASM on the **2.0 engine**, which is a
prerelease; the newest stable build (1.32.0, engine 1.4.3) loads `markdown` but
its functions fail, and `sitting_duck` does not load. The page pins the
prerelease exactly (`1.33.1-dev129.0`) for that reason, and for the Quack tier
below, which needs the same engine as the R server.

## Server analytics — live queries and semantic search

```r
install.packages(c("duckdb", "callr", "DBI", "httpuv"))
tardoc::view_tardoc_db()
```

**The first call builds the database** from the same `_targets.R` and roxygen
sources, if `tardoc/tardoc.duckdb` is not already there. Later calls reuse it;
`db_extensions = TRUE` rebuilds with the community extensions.

`view_tardoc_db()` rebuilds `tardoc.duckdb` when `document_targets()` has been
run since the database was built, so the analytics never silently describe an
older pipeline; a database built with the community extensions is rebuilt with
them.

Then two local services start:

- A **DuckDB Quack server** (`callr::r_bg()`) serving the database on port 9494.
  The browser's DuckDB WASM attaches with the
  [Quack protocol](https://duckdb.org/2026/05/12/quack-remote-protocol) and runs
  every query server-side.
- A minimal **httpuv** server on port 9000 delivering the session HTML.

Both listen on `127.0.0.1`, so only your own machine can reach them. The chat
endpoint answers with your LLM credentials and the server reads files from the
docs folder, so it refuses requests from any page it did not serve itself and
never serves a path that leaves the folder. To let others on a trusted network
in, pass `host = "0.0.0.0"` deliberately.

`view_tardoc_db()` waits for the Quack port to accept a connection before handing
the page over — typically a few seconds, most of it the one-off extension
install. If the server does not come up it says why, and the viewer serves the
JSON snapshot instead, with the reason on the **JSON** chip's tooltip and in the
browser console.

> **Quack needs a matching DuckDB WASM.** The browser and the server must run
> the same DuckDB engine, 1.5.3 or newer. The viewer pins the
> `@duckdb/duckdb-wasm` prerelease `1.33.1-dev129.0`, whose engine (2.0.1)
> matches the current R `duckdb` package; the newest *stable* build (1.32.0,
> engine 1.4.3) cannot authenticate. If the engines differ the viewer says so on
> the **JSON** chip and serves the snapshot — rebuilt on every
> `view_tardoc_db()` call, so it is current, just not live. Evidence, and what
> to change after upgrading `duckdb`, are in the
> [Quack design note](notes/quack-remote-access.html).

### Semantic search

Off by default. `db_extensions` is `FALSE`, so the first build installs no
community extensions. Run `view_tardoc_db(db_extensions = TRUE)` once and, if
the extensions can be installed, the database gains embeddings and an index of
your notes. "Find targets related to outlier removal" then works even when
those words appear in no description.

| Extension | Provides | Install |
|---|---|---|
| `subtoken` | Embeddings for targets, functions and sections | `INSTALL subtoken FROM community` |
| `markdown` | Notes and pages as one searchable row per section | `INSTALL markdown FROM community` |
| `duckdb_mcp` | MCP server + config | `INSTALL duckdb_mcp FROM community` |

`subtoken` carries its model inside the extension (256-dimension static
embeddings), so nothing is downloaded at build or query time and no API key is
involved. The corpus is hundreds of rows, so the meaning half is an exact cosine
scan, not an approximate index: there is nothing to build, save or keep in step with
the database. (This replaces `quackformers`, which fetched a BERT model on
first use, and `faiss`, whose community build lagged the DuckDB release.)

The browser's DuckDB cannot embed a question, so the page asks the R server
(`POST /semantic`, same-origin only, the question passed as a bound parameter)
and shows the best matches.

![Semantic search for "why do we drop readings instead of fixing them": the clean target, the note that explains the decision, and related functions, each marked as a meaning match, a keyword match or both](man/figures/analytics-semantic.png)

Two kinds of match are combined. **Meaning** ranks every row by how close its
embedding is to the question's; **keyword** runs the BM25 index, which finds an
exact rare word that a small embedding model cannot see. The two lists are
merged by reciprocal rank (meaning counts for more), so a row both agree on
rises to the top, and the `match` column says which found it (`meaning`,
`keyword` or `both`; `score` is the cosine similarity, empty for a keyword-only
match).

The results are tidied for reading: a target's or function's generated page does
not appear beside the target or function itself, a note appears once (its best
section), the empty note stubs tardoc creates are never indexed, and a meaning
match below 0.2 is dropped — the embedding is small and static, so below that it
is closer to noise than to an answer. A question that matches nothing returns
nothing and says so, instead of ranking noise. It is weakest on a single rare
word or a synonym the model has not seen ("outliers" does not find "out-of-range"
readings); the keyword half and a rephrased question are the remedy.

`markdown` adds a `doc_sections` table built from `tardoc/notes/`, the target
pages and the function pages: one row per heading, and one row for a page with
no headings. Dependency-graph diagrams are dropped from the text. The sections
get a full-text index and embeddings like everything else.

> **Windows.** The community-extension layers (`subtoken`, `markdown`, and the
> opt-in `sitting_duck` for non-R code) have been run on Linux and macOS. On the
> Windows CI runner, loading them ended the R session, so they are not tested
> there and I cannot say they work. Everything else, including the core
> database and full-text search, is tested on Windows.

Each step is wrapped in `tryCatch`. If an extension is unavailable the build
continues, `_meta` records the flag, and `_meta_detail` records *why* the layer
was skipped:

```r
con <- duckdb::dbConnect(duckdb::duckdb(), "tardoc/tardoc.duckdb", read_only = TRUE)

DBI::dbGetQuery(con, "SELECT * FROM _meta")
#   has_fts  has_embeddings  has_markdown  has_mcp
#      TRUE            TRUE          TRUE     TRUE

DBI::dbGetQuery(con, "SELECT * FROM _meta_detail")
#   capability  available  reason
#   embeddings       TRUE  NA
#   fts              TRUE  NA
#   markdown         TRUE  NA
#   mcp              TRUE  NA
```

After a plain `view_tardoc_db()` only `has_fts` is `TRUE` — FTS is a core DuckDB
extension and the other three are community ones that `db_extensions` gates. A
layer that did not build carries its reason instead of `NA`: the extension
manager's own error, or `db_extensions = FALSE` when you never asked for it.

### The SQL editor

Both analytics pages — the static WASM page and the live server page — share one
query editor. It is a code editor, not a plain text area: syntax colouring, line
numbers, bracket matching, and a completion popup that opens as you type.

- **Completion** comes from two places. DuckDB's own `autocomplete` extension
  (`sql_auto_complete`, loaded in the browser) knows the grammar, so it offers
  keywords and functions in context; the attached database's catalog adds every
  table and column, labelled with its type (`targets · VARCHAR`). After `FROM`
  or `JOIN` you are offered tables, not columns. `Tab` or `Enter` accepts.
- **`Ctrl+Enter`** (`Cmd+Enter` on a Mac) runs the query. **`Alt+Up` / `Alt+Down`**
  walk back through the last thirty you ran, kept in your browser only.
- The table names above the editor insert themselves when clicked, and the
  quick queries on the left load their SQL into the editor so you can adjust
  them.
- Long list values — an embedding is 256 numbers — show as `[256 values]` with
  the first few in a tooltip, instead of filling the table.

The editor is [Ace](https://ace.c9.io), loaded from cdnjs at a pinned version
with integrity hashes. If it cannot load — offline, or the CDN blocked — the
page falls back to a plain text box and everything else still works; the
completion indicator under the editor says which source is active. Two
extensions were considered and not used: `fuzzycomplete` has no browser build,
and the community `dplyr` extension is not available in DuckDB-WASM, so the tab
now says plain **SQL**.

## LLM chat

```r
# Cloud providers
tardoc::view_tardoc_db(llm_chat = ellmer::chat_openai())
tardoc::view_tardoc_db(llm_chat = ellmer::chat_anthropic())
tardoc::view_tardoc_db(llm_chat = ellmer::chat_google_gemini())

# Local - Ollama (free, manages models)
tardoc::view_tardoc_db(llm_chat = ellmer::chat_ollama("llama3.2"))

# Local - llama.cpp server
tardoc::view_tardoc_db(
  llm_chat = ellmer::chat_openai_compatible(
    base_url = "http://localhost:8080/v1",
    model    = "my-model"
  )
)
```

Adds a **Chat** tab to the analytics viewer. The LLM runs entirely server-side via
[ellmer](https://ellmer.tidyverse.org/) — no API keys in the browser, no
provider-specific JavaScript. The browser sends plain text to the `/chat` httpuv
endpoint; ellmer processes it with a `run_sql` tool registered against the live
DuckDB connection and decides whether to run one query, several, or none. Every
statement executed is shown inline in the chat beside the interpretation.

Built-in conversation starters cover onboarding ("overview of this pipeline, the
main data flow, and targets I should know about first"), impact analysis ("if I
change how `clean_data` works, which downstream targets would be affected"), a
health check, and finding the most depended-upon targets.

> **Local model caveat.** Description and explanation generation (`llm = TRUE`)
> are simple completions that work with any model. The chat requires reliable
> tool calling, which smaller local models handle inconsistently.

## MCP — Claude Desktop and Claude Code

```r
tardoc::serve_tardoc_mcp()
```

Starts the `duckdb_mcp` extension as an MCP server, exposing `tardoc.duckdb` as a
live data source, and prints a config snippet to paste into
`claude_desktop_config.json`. Questions like *"which targets depend on
`clean_raw`?"* are then answered by running SQL against the database rather than
from the model's context window.

**This needs a database built with extensions.** `serve_tardoc_mcp()` reads
`tardoc/tardoc.duckdb` and the `tardoc/tardoc_mcp_config.json` written beside it,
and both come from `view_tardoc_db(db_extensions = TRUE)` — neither is produced by
`document_targets()`.

The MCP server also listens on `127.0.0.1` only; `serve_tardoc_mcp(host = ...)`
changes that, with the same caution — the database holds your pipeline's code
and notes.
