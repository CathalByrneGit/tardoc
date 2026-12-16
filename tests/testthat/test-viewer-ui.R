# tests/testthat/test-viewer-ui.R
#
# The status header on target and function pages, the legend, and the page
# styling. The header and legend are built by plain JavaScript functions, so
# they are run under node against a small graph.

tpl_ui <- function(name = "viewer.html") .load_template(name)

# Source of one top-level `function name(...) { ... }`, by brace matching.
js_fn <- function(src, name) {
  start <- regexpr(paste0("function ", name, "\\("), src)
  chars <- strsplit(substring(src, start), "")[[1]]
  depth <- 0L; opened <- FALSE
  for (i in seq_along(chars)) {
    if (chars[i] == "{") { depth <- depth + 1L; opened <- TRUE }
    if (chars[i] == "}") depth <- depth - 1L
    if (opened && depth == 0L) return(paste(chars[seq_len(i)], collapse = ""))
  }
  stop("no closing brace for ", name)
}

run_node_ui <- function(expr, nodes) {
  s <- tpl_ui()
  harness <- c(
    vapply(c("rfEsc", "fmtBytes", "fmtSecs", "fmtWhen", "statFact", "statHeadHtml", "legendHtml"),
           function(f) js_fn(s, f), character(1)),
    sprintf("const GRAPH = { nodes: %s };", jsonlite::toJSON(nodes, auto_unbox = TRUE, null = "null")),
    "const RF_BY_ID = {}; GRAPH.nodes.forEach(n => { RF_BY_ID[n.id] = n; });",
    "const HAS_FN_NODES = GRAPH.nodes.some(n => n.kind === 'function');",
    "const HAS_CP_NODES = GRAPH.nodes.some(n => n.on_critical_path);",
    sprintf("console.log(JSON.stringify(%s));", expr))
  f <- withr::local_tempfile(fileext = ".js")
  writeLines(harness, f)
  jsonlite::fromJSON(system2("node", f, stdout = TRUE))
}

built <- list(id = "clean", kind = "stem", status = "uptodate", status_label = "Up to date",
              last_built = "2026-11-24 15:20:11", seconds = 2.5, bytes = 2600,
              branched = FALSE, n_branches = 0L, progress = "completed", error = "",
              downstream = list("report"), upstream = list())

test_that("a built target's header shows its status, runtime and size", {
  skip_if(Sys.which("node") == "", "node is not available")
  h <- run_node_ui("statHeadHtml(RF_BY_ID.clean)", list(built))
  expect_match(h, 'class="stat-head uptodate"', fixed = TRUE)
  expect_match(h, '<span class="pill uptodate">Up to date</span>', fixed = TRUE)
  expect_match(h, "2.50 s", fixed = TRUE)
  expect_match(h, "2.6 kB", fixed = TRUE)
  expect_false(grepl("Error", h, fixed = TRUE))
})

test_that("an errored target's header leads with the error's first line", {
  skip_if(Sys.which("node") == "", "node is not available")
  bad <- modifyList(built, list(id = "broken", status = "errored", status_label = "Errored",
                                error = "boom: table missing\nin step 3"))
  h <- run_node_ui("statHeadHtml(RF_BY_ID.broken)", list(bad))
  expect_match(h, "pill errored", fixed = TRUE)
  expect_match(h, "boom: table missing", fixed = TRUE)
  expect_false(grepl("step 3", h, fixed = TRUE))
})

test_that("markup in a value cannot break out of the header", {
  skip_if(Sys.which("node") == "", "node is not available")
  bad <- modifyList(built, list(id = "x", status = "errored", status_label = "Errored",
                                error = "<img src=x onerror=alert(1)>"))
  h <- run_node_ui("statHeadHtml(RF_BY_ID.x)", list(bad))
  expect_false(grepl("<img", h, fixed = TRUE))
  expect_match(h, "&lt;img", fixed = TRUE)
})

test_that("a function's header says how many targets use it", {
  skip_if(Sys.which("node") == "", "node is not available")
  fn <- list(id = "f", kind = "function", status = "function", downstream = list("a", "b"))
  tg <- list(id = "a", kind = "stem"); tg2 <- list(id = "b", kind = "stem")
  h <- run_node_ui("statHeadHtml(RF_BY_ID.f)", list(fn, tg, tg2))
  expect_match(h, "pill function", fixed = TRUE)
  expect_match(h, "2 targets", fixed = TRUE)
})

test_that("the legend names every state, and only offers what the graph has", {
  skip_if(Sys.which("node") == "", "node is not available")
  l <- run_node_ui("legendHtml(true)", list(built))
  for (state in c("up to date", "outdated", "errored", "not built"))
    expect_match(l, state, fixed = TRUE)
  expect_false(grepl("function", l, fixed = TRUE))        # no function nodes
  expect_false(grepl("critical path", l, fixed = TRUE))   # none on a critical path
  both <- run_node_ui("legendHtml(true)", list(built, list(id = "f", kind = "function"),
                                               list(id = "z", on_critical_path = TRUE)))
  expect_match(both, "function", fixed = TRUE)
  expect_match(both, "critical path", fixed = TRUE)
})

test_that("the viewer drops the Details rows the header already shows", {
  s <- tpl_ui()
  expect_match(s, "function trimDetails(root)", fixed = TRUE)
  expect_match(s, "'Status', 'Last built', 'Last run', 'Branching', 'Runtime', 'Size'", fixed = TRUE)
})

test_that("the not-built state recedes and function nodes are drawn", {
  s <- tpl_ui()
  expect_match(s, ".badge-na{background:transparent", fixed = TRUE)
  expect_match(s, ".tnode.unbuilt{border-style:dashed", fixed = TRUE)
  # Local graphs draw functions as triangles too, not only the overview.
  expect_match(s, "n.kind === 'function' ? [fnTriangle()] : []", fixed = TRUE)
})

test_that("a long overview note is clamped on a phone, with a way to read it", {
  s <- tpl_ui()
  expect_match(s, "#home-overview.clampable:not(.open)", fixed = TRUE)
  expect_match(s, "more.textContent = open ? 'Show less' : 'Read more'", fixed = TRUE)
})

test_that("the analytics page links back, escapes cells and has a phone layout", {
  a <- tpl_ui("analytics.html")
  expect_match(a, 'id="back" href="viewer.html"', fixed = TRUE)
  expect_match(a, "const escH", fixed = TRUE)
  expect_false(grepl("<td title=\"${v.replace", a, fixed = TRUE))
  expect_match(a, "@media (max-width:760px)", fixed = TRUE)
  expect_match(a, "STATUS_CLASS = {uptodate:'ok', errored:'err', outdated:'warn'}", fixed = TRUE)
})

test_that("the SQL box is an editor with DuckDB-aware completion, and falls back to a textarea", {
  a <- tpl_ui("analytics.html")
  # Pinned, with integrity hashes, from cdnjs like the viewer's other libraries.
  expect_match(a, "cdnjs.cloudflare.com/ajax/libs/ace/1.45.2/", fixed = TRUE)
  expect_equal(length(gregexpr("sha384-", a, fixed = TRUE)[[1]]) >= 4L, TRUE)
  # Completion comes from DuckDB's own extension plus the attached catalog.
  expect_match(a, "sql_auto_complete(", fixed = TRUE)
  expect_match(a, "FROM duckdb_columns()", fixed = TRUE)
  # The question is bound as a string literal, never spliced raw.
  expect_match(a, "sql_auto_complete(${sqlStr(text)})", fixed = TRUE)
  # Run, history, and a way back if the CDN is blocked.
  expect_match(a, "Ctrl-Enter", fixed = TRUE)
  expect_match(a, "recallQuery", fixed = TRUE)
  expect_match(a, "using the plain box", fixed = TRUE)
  expect_match(a, '<textarea id="sql-ed"', fixed = TRUE)
  # Everything reads the query through one accessor, not the textarea directly.
  expect_false(grepl("getElementById('sql-ed').value=rq", a, fixed = TRUE))
  # dplyr was never available in the browser build; the tab no longer claims it.
  expect_false(grepl("SQL / dplyr", a, fixed = TRUE))
})

test_that("long list values in a result are summarised, not printed", {
  a <- tpl_ui("analytics.html")
  expect_match(a, "`[${raw.length} values]`", fixed = TRUE)
})

test_that("both analytics pages share one editor, result table and stylesheet", {
  a <- tpl_ui("analytics.html"); w <- tpl_ui("wasm_analytics.html")
  for (page in list(a, w)) {
    expect_false(grepl("{{include:", page, fixed = TRUE))          # fully expanded
    expect_match(page, "const sqlStr", fixed = TRUE)
    expect_match(page, "function initEditor()", fixed = TRUE)
    expect_match(page, "function resultRows(r)", fixed = TRUE)
    expect_match(page, "#ed-card{", fixed = TRUE)
  }
  # One copy of each, not one per page, in the source templates.
  src <- function(f) paste(readLines(system.file("templates", f, package = "tardoc"), warn = FALSE), collapse = "\n")
  expect_false(grepl("function initEditor", src("analytics.html"), fixed = TRUE))
  expect_false(grepl("function initEditor", src("wasm_analytics.html"), fixed = TRUE))
  expect_match(src("analytics.html"), "{{include:sql_common.js}}", fixed = TRUE)
  expect_match(src("wasm_analytics.html"), "{{include:sql_common.js}}", fixed = TRUE)
})

test_that("the WASM page quotes its search and lineage input, and links back and across", {
  w <- tpl_ui("wasm_analytics.html")
  expect_false(grepl("replace(/'/g", w, fixed = TRUE))              # the no-op escape
  expect_false(grepl("to_target='${t}'", w, fixed = TRUE))
  expect_match(w, "to_target=${sqlStr(t)}", fixed = TRUE)
  expect_match(w, "from_target AS name,1 AS depth", fixed = TRUE)     # bare alias does not parse
  expect_match(w, "match_bm25(t.name,", fixed = TRUE)
  expect_match(w, 'id="back" href="viewer.html"', fixed = TRUE)
  v <- tpl_ui("viewer.html")
  expect_match(v, 'id="nav-analytics" href="wasm_analytics.html"', fixed = TRUE)
})

test_that("a timestamp column is shown as a date, not epoch milliseconds", {
  expect_match(tpl_ui("analytics.html"), "isoString|toISOString", ignore.case = TRUE)
  expect_match(tpl_ui("wasm_analytics.html"), "/^Timestamp/.test(String(f.type))", fixed = TRUE)
})

test_that("the inspect panel opens a function on the Functions tab, not as a target", {
  s <- tpl_ui()
  # "Open full page" used to call showTab('targets') / loadPage('targets', id)
  # for every node, so a function opened under #targets: with no content.
  expect_match(s, "const type = n.kind === 'function' ? 'functions' : 'targets';", fixed = TRUE)
  expect_false(grepl("showTab('targets');\n    loadPage('targets', n.id);", s, fixed = TRUE))
  expect_match(s, "showTab(type);\n    loadPage(type, n.id);", fixed = TRUE)
})

test_that("a search result opens its page: the key is plural, like the sidebar's rows", {
  s <- tpl_ui()
  # The search index says "target" / "function"; PAGE_MAP is keyed "targets:" /
  # "functions:". The singular key found no page, so every click on a search
  # result showed "No content found" (and set #target: in the address bar).
  expect_match(s, "const tab = it.type === 'function' ? 'functions' : 'targets';", fixed = TRUE)
  expect_match(s, "rfEsc(tab + ':' + it.name)", fixed = TRUE)
  expect_false(grepl("rfEsc(it.type + ':' + it.name)", s, fixed = TRUE))
  # ...and the keys the sidebar and the page map use are the plural ones.
  expect_match(s, "PAGE_MAP[p.type + ':' + p.name]", fixed = TRUE)
})
