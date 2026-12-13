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
  writeLines("A note in plain prose with no heading.", file.path(cfg$notes_dir, "plain.md"))
  writeLines(c("# Target: alpha", "", "<!-- tardoc:generated -->", "## Command", "",
               "```r", "f(1)", "```", "", "```mermaid", "graph LR", "a --> b", "```"),
             file.path(cfg$targets_dir, "alpha.md"))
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

test_that("semantic search ranks the closest meaning first, with no model download", {
  skip_if_no_extension("subtoken", "markdown")
  db <- local_ext_db()
  con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE), db$path, read_only = TRUE)
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)
  DBI::dbExecute(con, "LOAD subtoken;")
  res <- .semantic_search(con, "sensor drift weekly check")
  expect_named(res, c("type", "name", "description", "score"))
  expect_true(nrow(res) > 0)
  expect_true(all(diff(res$score) <= 0))               # best first
  expect_match(res$name[1], "notes/index.md")          # the note about drift
  expect_true("section" %in% res$type)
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
