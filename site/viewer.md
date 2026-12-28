---
title: The viewer
---

`document_targets()` writes `tardoc/viewer.html`: one self-contained file that
opens in any browser with no server and no R. All pipeline content is inlined;
the rendering libraries — `marked`, `fuse.js`, and React with React Flow for the
graph — load from jsDelivr and cdnjs at pinned versions with subresource
integrity, so the page needs network access the first time it is opened and comes
from the browser cache afterwards.

```r
tardoc::document_targets(pkg_name = "My pipeline")
tardoc::view_tardoc()
```

![The tardoc viewer showing an interactive targets pipeline dependency graph](man/figures/viewer-overview.png)

Everything below was generated from the runnable example pipeline in
`inst/examples/station-monitoring` — nothing is hand-written. The
[live demo](example/) is that pipeline, rebuilt on every push.

## An overview in your own words

The home page opens with whatever you write in `tardoc/notes/index.md` —
what the pipeline is for, who owns it, what a newcomer should read first —
below the graph. It is created as an empty stub on the first run and
never overwritten, like every other note. While it is empty the home page shows
just the health line and the graph.

## The pipeline graph

The home page leads with health: one sentence ("5 targets are out of date",
or "All 7 targets are up to date") and a chip per status. Clicking a chip
filters both the graph and the sidebar to those targets. The graph comes next,
above the fold: drag to pan, scroll to zoom, a minimap on desktop, and a
legend underneath.

The toolbar above it holds the selector filter, an **on nodes** menu that
chooses what each node shows (status, runtime or size), a **functions** toggle
and a **critical path** toggle. With functions on, they sit on a rail above the
targets, each placed over the first target that uses it, joined by dotted
edges and captioned "used by N".

![The graph with functions switched on: triangles on a rail above the targets that use them](man/figures/viewer-functions.png)

Clicking a node opens an inspect panel, docked beside the graph on wide
screens so nothing is covered. The sidebar carries a status dot and a count
for each section; pills appear only for errored and outdated targets.

![The inspect panel open on a target, showing its description, command, build details and neighbours](man/figures/viewer-inspect.png)

The panel shows the target's description and command, its branching `pattern`
when it is a dynamic target, any error or warnings, build details (format,
repository, iteration, last built, runtime, size), and its neighbours as
clickable chips. **Open full page →** navigates the viewer to that target.

The graph is React Flow, not mermaid. The generated `.md` files
still carry a `mermaid` fence so they render on GitHub and anywhere else markdown
is read; the viewer replaces that fence with a live graph built from the same
data.

### Follow a chain

Clicking a node also fades everything outside its neighbourhood, so *what does
this feed, and what feeds it?* is answered at a glance rather than by tracing
edges. A bar above the graph sets the direction (upstream, downstream or both)
and the depth (1, 2, 3 or all), and counts what is lit. Clicking the empty
canvas, or **clear focus**, puts the graph back.

Traversal is directional — upstream follows edges backwards only — so a helper
function shared by a dozen targets does not drag the other eleven into the
neighbourhood. Functions are counted only while **show functions** is on.

### Filter the graph

The box above the graph filters it with selectors in the style of dbt's
`--select`: `clean+` is a target and everything downstream, `+report` is
everything upstream, `2+report` limits the depth, `ingest_*` is a wildcard,
`a,b` intersects and `-name` removes. `clean+ -report` is "what `clean` feeds,
except the report".

The [selector guide](selectors.html) has the full grammar, recipes, and how it
differs from dbt.

## What a target holds

Off by default, `previews = TRUE` adds the stored value to the inspect panel
and the target page: for a data frame, its class, dimensions, column types and
first five rows; for a model, test, plot or time series, a short tailored
summary (coefficients, test statistic and p-value, layers, frequency); and for
anything else, the class and a compact `str()`.

```r
tardoc::document_targets(previews = TRUE, preview_max_mb = 10)
```

The [live demo](example/#targets:readings) has previews switched on.

![A target page with a value preview: class, dimensions, column types and the first five rows](man/figures/viewer-preview.png)

Previews only read the store (`targets::tar_read_raw()`; nothing is written) and skip unbuilt, errored, branched, file, URL and oversize targets
with a note. The values are embedded in the HTML, so only turn this on if the
docs can be shared as widely as the data.

## Freshness, not just errors

Every target is classified `Up-to-date`, `Outdated`, `Errored` or `Not built`.
Outdated comes from
[`tar_outdated()`](https://docs.ropensci.org/targets/reference/tar_outdated.html):
a target whose command, dependencies or upstream targets changed since it was
built, even though it never errored.

![The viewer after an upstream function changed: two targets up to date, five marked outdated](man/figures/viewer-outdated.png)

Staleness propagates. Editing one function marked `clean` and everything
downstream of it outdated, while `raw_path` and `readings` stayed current — the
distinction an error-only status cannot draw.

## Target pages

![A target page showing status, command, functions called and a local dependency graph](man/figures/viewer-target.png)

Per target: a status header first — a coloured pill (up to date, outdated,
errored, not built), then when it was last built, runtime, size, branching and
what it did on the last run, with the first line of the error for a failed
target. Below it: the R command, the functions it calls, and a local dependency
graph centred on that target with its immediate upstream and downstream
neighbours. A function page's header says how many targets use it. The page's
own Details table keeps only what the header does not show (format, repository,
iteration, when they are not the defaults).

On the graphs a target carries its state as a coloured stripe — green, amber,
red — and *not built*, the state every target is in before a first run, is
deliberately quiet, in the sidebar as well. Functions are triangles. A small
legend under each graph says which is which; clicking any neighbour navigates
to it.

A target that produced a report gets an **Output** section with an **Open report**
button — see [Publishing reports](publishing.html#sec:publishing-reports).

A dynamic target additionally lists **each branch** with its own runtime, size
and error. Failed branches are always listed, however many branches there are.

Deep links work: `viewer.html#targets:clean` opens that page directly, and
selecting a page updates the hash.

### What is missing

A **Described** card on the home page counts the targets with a description.
When any are missing, or any function has no roxygen block, the card opens a
list of them, each a link to its page. What counts is what the reader sees: a
description from `description =` in `_targets.R`, or one written by
`llm = TRUE`.

### Build history

A target page ends with its own history once it has been built twice: runtime
and size across its real builds, drawn as small trend lines you can hover for
the build time. A target that was not rebuilt between two documentation runs
adds no point, so the line shows builds rather than runs of the docs. It reads
the same `tardoc/history.json` as *Since the last build*, keeping the last 30
builds of each target.

## Function pages

![A function page showing rendered roxygen documentation above the function source](man/figures/viewer-function.png)

Roxygen is rendered to HTML — title, description, arguments, return value — with
the **verbatim source** underneath: comments, blank lines and the author's own
formatting intact. The source is read from the file by srcref rather than
reconstructed with `deparse()`, which discards every comment inside a function.

Code blocks over 40 lines are clamped with a *Show all N lines* control, and
every block has an **Expand** pop-out for a full-screen read.

![A long function clamped, with a fade, a Show all 113 lines bar and an Expand button in the corner](man/figures/viewer-code-clamp.png)

A 113-line function: clamped from 2.6 screens to 1.5, with the full text one
click away and a pop-out for reading it at full width. Short blocks are left
exactly as they are — the median function in real R code is about a dozen lines,
and capping those would add a scrollbar to something that already fits.

## Search

![Fuzzy search results across targets and functions](man/figures/viewer-search.png)

Fuse.js indexes names, descriptions and commands across targets and functions
together, since you rarely know in advance whether what you want is a target or
the function behind it. It is weighted toward names, so exact matches rank first.

## Where the time goes

![The critical path highlighted on the graph, with the run diff and the slowest and largest targets below](man/figures/viewer-profile.png)

- **The critical path** — the longest dependency chain, whose total is the floor
  on a full rebuild however many workers you give it. Toggling it on the graph
  dims everything off that chain.
- **Slowest and largest targets** — every bar is a link to that target's page.
- **Since the last build** — what rebuilt, what changed status, what got
  meaningfully slower or larger. One snapshot per build is appended to
  `tardoc/history.json`, and only when something differs from the previous build.

## LLM-generated descriptions

```r
# Auto-generate descriptions for undescribed targets and explain all functions
# Reads OPENAI_API_KEY env var by default
tardoc::document_targets(llm = TRUE)

# Ollama - local, free, no API key
tardoc::document_targets(llm = TRUE, llm_provider = "ollama", llm_model = "llama3.2")

# Anthropic
tardoc::document_targets(llm = TRUE, llm_provider = "anthropic")

# llama.cpp or any OpenAI-compatible server
tardoc::document_targets(
  llm          = TRUE,
  llm_provider = "openai_compatible",
  llm_base_url = "http://localhost:8080/v1",
  llm_model    = "my-model"
)

# Pass an ellmer Chat object directly
tardoc::document_targets(llm = TRUE, llm_chat = ellmer::chat_groq())
```

Requires [ellmer](https://ellmer.tidyverse.org/). Calls are made only for
targets where `description = ""` and for every function page, and the results are
written back into the `.md` files inside the generated block — so they are
reviewable in a diff, and editable.

Nothing is paid for twice. A target already described on its page keeps that
description, and a function's explanation is cached (in `llm_cache.json`, beside
the docs) and reused while its source and docs are unchanged. Descriptions the
model wrote reach the search index, graph panel, `llms.txt` and analytics too,
not only the page. `llm_refresh = TRUE` regenerates everything.

## On large pipelines

Checked against a synthetic pipeline of **420 targets and 120 functions**.

A flat sidebar does not survive that: it was 420 rows and 12,600px of scroll, of
which a 900px viewport showed 7%. The default list is grouped by status and
capped at 40 — **errored and outdated targets are never truncated**, because they
are the reason you opened the page, while the healthy majority is summarised as
*Showing 40 of 420 · show all*. Functions group by the file that defines them.

![The sidebar grouped by status: five outdated targets listed first, then the two that are up to date](man/figures/viewer-sidebar-groups.png)

The default view answers "what needs attention" rather than listing everything
alphabetically. Navigating to something the cap hides pins it at the top under
**Current**, so the sidebar always shows where you are. Search reaches the rest.

### Grouping the graph

420 nodes in a layered layout is a line nobody can read. When tardoc can find a
grouping worth offering, the overview gets a **group** toggle that collapses it to
one node per group; clicking a group drills into it, and *back to groups*
returns. The flat graph stays the default — grouping is an option, not a rewrite
of the view.

![The 420-target pipeline collapsed to six group nodes, each labelled with its file and target count](man/figures/viewer-grouped.png)

The groups are found rather than configured. `target_groups()` tries four signals
in descending order of authority and takes the first that clears a quality bar:

| Signal | What it uses |
|---|---|
| `declaration` | The file each target is declared in — parsed from `_targets.R` and everything it sources. A project split into `targets/ingest.R`, `targets/model.R` has already declared its grouping |
| `functions` | The source file of the functions a target calls |
| `prefix` | A shared name prefix: `ingest_01`, `ingest_02` → `ingest` |
| `depth` | Bands of dependency depth. A last resort |

A grouping only counts if it has 2–20 groups, averages at least three members
each, and has no group holding more than 70% of the pipeline — so a bad grouping
is rejected rather than shown. Below 15 targets `auto` does not group at all:
seven targets read fine as a list.

**Authority beats arithmetic.** On a long chain, depth bands score *better* than a
name prefix — six tidy bands against three uneven groups — but they are the worse
reading of the pipeline. Taking the first signal past the bar rather than the
highest-scoring one is what keeps the precedence meaningful. There is a test
pinning exactly that.

Force or disable it with `document_targets(group_by = "declaration")`,
`"prefix"`, `"none"` and so on. A named method is honoured even when it falls
short of the bar; only `"auto"` is fussy.

### Still open

The viewer is a single self-contained file — 1.1 MB for the 420-target pipeline —
and it grows with the number of pages. Roughly a third of that is the graph
payload, much of which duplicates the search index, so slimming it is the next
move. Splitting pages into separately fetched files would scale further but costs
`file://` support, which is worth more.
