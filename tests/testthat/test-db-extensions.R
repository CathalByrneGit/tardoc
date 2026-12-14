# tests/testthat/test-db-extensions.R
#
# The community-extension layers of tardoc.duckdb, against the real extensions.
# They are downloaded from the DuckDB registry, so each test skips where that is
# not possible (offline, or no build for this DuckDB version) rather than failing.

skip_if_no_extension <- function(...) {
  skip_on_cran()
  # Installing and loading these community extensions ended the whole R session
  # on the Windows CI runner (no error, the process just stopped), so they are
  # not exercised there. The layers are opt-in and each step is wrapped in
  # tryCatch, but a native crash is not something tryCatch can see.
  skip_on_os("windows")
  skip_if_not_installed("duckdb")
  skip_if_not_installed("DBI")
  for (ext in c(...)) {
    ok <- tryCatch({
      con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE))
      DBI::dbExecute(con, sprintf("INSTALL %s FROM community; LOAD %s;", ext, ext))
      DBI::dbDisconnect(con, shutdown = TRUE)
      TRUE
    }, error = function(e) FALSE)
    if (!ok) skip(paste0("community extension '", ext, "' is not available here"))
  }
}

ext_query <- function(path, f) {
  con <- duckdb::dbConnect(duckdb::duckdb(), path, read_only = TRUE)
  on.exit(duckdb::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  f(con)
}

# A site with notes and a function page, and the database built over it.
local_ext_db <- function(env = parent.frame()) {
  tmp <- withr::local_tempdir(.local_envir = env)
  cfg <- mock_cfg(tmp)
  setup_site_dirs(cfg)
  dir.create(file.path(cfg$notes_dir, "targets"), recursive = TRUE, showWarnings = FALSE)
  writeLines(c("# Overview", "", "Weekly check of sensor drift across the stations.", "",
               "## Caveats", "", "Readings outside the probe range are dropped."),
             file.path(cfg$notes_dir, "index.md"))
  writeLines("A note in plain prose with no heading. The kestrel nests on the north mast.",
             file.path(cfg$notes_dir, "plain.md"))
  # An unwritten note is only comments: it must not be indexed.
  writeLines(c("<!-- Notes for target: alpha -->", "<!-- This file is yours. -->"),
             file.path(cfg$notes_dir, "targets", "alpha.md"))
  writeLines(c("# Target: report", "", "<!-- tardoc:generated -->", "## Command", "",
               "```r", "f(1)", "```", "", "```mermaid", "graph LR", "a --> b", "```"),
             file.path(cfg$targets_dir, "report.md"))
  path <- suppressMessages(generate_tardoc_db(mock_targets_data(), character(), cfg,
                                              db_extensions = TRUE))
  list(path = path, cfg = cfg)
}

test_that("subtoken embeddings are stored and flagged", {
  skip_if_no_extension("subtoken")
  db <- local_ext_db()
  meta <- ext_query(db$path, function(con) DBI::dbGetQuery(con, "SELECT * FROM _meta"))
  expect_true(meta$has_embeddings[1])
  n <- ext_query(db$path, function(con) DBI::dbGetQuery(con,
    "SELECT count(*) n, min(len(embedding)) w FROM targets WHERE embedding IS NOT NULL"))
  expect_gt(n$n, 0)
  expect_equal(n$w, 256)
})

test_that("notes and pages become searchable sections", {
  skip_if_no_extension("markdown")
  db <- local_ext_db()
  expect_true(ext_query(db$path, function(con)
    DBI::dbGetQuery(con, "SELECT has_markdown FROM _meta")$has_markdown))
  s <- ext_query(db$path, function(con)
    DBI::dbGetQuery(con, "SELECT id, page, kind, title, text FROM doc_sections"))
  expect_true("notes/index.md" %in% s$page)
  expect_setequal(unique(s$kind[s$page == "notes/index.md"]), "note")
  expect_true(any(grepl("probe range", s$text, fixed = TRUE)))
  # A note with no headings at all is still indexed, as one whole section.
  expect_true("notes/plain.md" %in% s$page)
  expect_true(any(grepl("plain prose", s$text[s$page == "notes/plain.md"], fixed = TRUE)))
  expect_equal(anyDuplicated(s$id), 0L)
  # A section that is only a dependency-graph diagram is noise, not content.
  expect_false(any(grepl("graph LR", s$text, fixed = TRUE)))
})

test_that("an unwritten note is not indexed, so it cannot be a result", {
  skip_if_no_extension("markdown")
  db <- local_ext_db()
  s <- ext_query(db$path, function(con) DBI::dbGetQuery(con, "SELECT page FROM doc_sections"))
  expect_false("notes/targets/alpha.md" %in% s$page)
  expect_true("notes/index.md" %in% s$page)
})

local_ext_con <- function(db, env = parent.frame()) {
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE), db$path, read_only = TRUE)
  withr::defer(DBI::dbDisconnect(con, shutdown = TRUE), envir = env)
  DBI::dbExecute(con, "LOAD subtoken;")
  con
}

test_that("semantic search ranks the closest meaning first, with no model download", {
  skip_if_no_extension("subtoken", "markdown")
  db  <- local_ext_db()
  res <- .semantic_search(local_ext_con(db), "sensor drift weekly check")
  expect_named(res, c("type", "name", "description", "score", "match"))
  expect_true(nrow(res) > 0)
  expect_match(res$name[1], "notes/index.md")          # the note about drift
  expect_true("section" %in% res$type)
  expect_true(all(res$match %in% c("meaning", "keyword", "both")))
})

test_that("a generated page's sections fold into its target, not listed beside it", {
  skip_if_no_extension("subtoken", "markdown")
  db  <- local_ext_db()
  res <- .semantic_search(local_ext_con(db), "report command", n = 30L)
  # No section of targets/<x>.md or functions/<x>.md: the target row stands for it.
  gen <- res[res$type == "section" & grepl("^(targets|functions)/", res$name), ]
  expect_equal(nrow(gen), 0L)
  expect_true("report" %in% res$name[res$type == "target"])
  expect_equal(anyDuplicated(paste(res$type, res$name)), 0L)
})

test_that("a word the embedding does not know is still found, by keyword", {
  skip_if_no_extension("subtoken", "markdown")
  db  <- local_ext_db()
  res <- .semantic_search(local_ext_con(db), "kestrel")
  hit <- res[grepl("notes/plain.md", res$name, fixed = TRUE), ]
  expect_equal(nrow(hit), 1L)
  expect_true(hit$match %in% c("keyword", "both"))
})

test_that("a question that matches nothing returns nothing, not ranked noise", {
  skip_if_no_extension("subtoken", "markdown")
  db  <- local_ext_db()
  res <- .semantic_search(local_ext_con(db), "zzzz qqqq xxxx")
  expect_equal(nrow(res), 0L)
  expect_named(res, c("type", "name", "description", "score", "match"))
})

test_that("a quote in the question is data, not SQL", {
  skip_if_no_extension("subtoken")
  db <- local_ext_db()
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE), db$path, read_only = TRUE)
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  DBI::dbExecute(con, "LOAD subtoken;")
  expect_no_error(.semantic_search(con, "x'); DROP TABLE targets; --"))
  expect_gt(DBI::dbGetQuery(con, "SELECT count(*) n FROM targets")$n, 0)
})

test_that(".semantic_search refuses an empty question", {
  skip_if_not_installed("duckdb")
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE))
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  expect_error(.semantic_search(con, "   "), "Type a question")
})

test_that("/semantic is refused from another origin and without a connection", {
  app <- .analytics_app(tempdir(), tempfile(), port = 9000, llm_chat = NULL,
                        sql_log = new.env())
  call <- function(origin) app$call(list(
    PATH_INFO = "/semantic", REQUEST_METHOD = "POST", HTTP_ORIGIN = origin,
    rook.input = list(read = function() charToRaw('{"q":"x"}'))))
  expect_equal(call("http://evil.example")$status, 403L)
  r <- call("http://localhost:9000")
  expect_match(r$body, "not available")
})

test_that("a database from before the change still counts as extended", {
  skip_if_not_installed("duckdb")
  p <- tempfile(fileext = ".duckdb")
  con <- DBI::dbConnect(duckdb::duckdb(), p)
  DBI::dbWriteTable(con, "_meta", data.frame(has_embeddings = FALSE, has_faiss = TRUE,
                                             has_mcp = FALSE))
  DBI::dbDisconnect(con, shutdown = TRUE)
  expect_true(.db_had_extensions(p))
})
