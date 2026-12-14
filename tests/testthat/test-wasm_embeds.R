# tests/testthat/test-wasm_embeds.R
#
# What the static WASM page carries so the browser can run the markdown and
# sitting_duck extensions itself: the notes/pages markdown, and non-R source.

local_site <- function(env = parent.frame()) {
  tmp <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
  dir.create(file.path(tmp, "scripts"))
  cfg <- build_site_config(tmp, code_dirs = "scripts", code_languages = "python")
  setup_site_dirs(cfg)
  dir.create(file.path(cfg$notes_dir, "targets"), recursive = TRUE, showWarnings = FALSE)
  writeLines(c("# Overview", "", "Weekly check of drift."), file.path(cfg$notes_dir, "index.md"))
  # An unwritten note is only comments.
  writeLines(c("<!-- Notes for target: a -->", "<!-- This file is yours. -->"),
             file.path(cfg$notes_dir, "targets", "a.md"))
  writeLines(c("# Function: `f`", "", "<!-- tardoc:generated -->", "## Description", "", "Does f.",
               "", "```mermaid", "graph LR", "a --> b", "```", "<!-- tardoc:end -->"),
             file.path(cfg$functions_dir, "f.md"))
  writeLines(c("def f(x):", "    return x"), file.path(tmp, "scripts", "a.py"))
  list(cfg = cfg, tmp = tmp)
}

test_that("embedded docs: notes first, stubs and diagram fences left out", {
  s <- local_site()
  docs <- .embedded_docs(s$cfg)
  paths <- vapply(docs, `[[`, "", "path")
  expect_equal(paths[1], "notes/index.md")                 # the person's words lead
  expect_false("notes/targets/a.md" %in% paths)            # an unwritten stub is nothing
  expect_true("functions/f.md" %in% paths)
  txt <- docs[[match("functions/f.md", paths)]]$text
  expect_false(grepl("mermaid|graph LR|<!--", txt))
  expect_match(txt, "Does f.", fixed = TRUE)
})

test_that("embedded docs stay under the cap, keeping whole files and the notes", {
  s <- local_site()
  big <- paste(rep("word", 4000), collapse = " ")
  writeLines(big, file.path(s$cfg$functions_dir, "big.md"))
  expect_message(docs <- .embedded_docs(s$cfg, cap = 1000), "left out")
  paths <- vapply(docs, `[[`, "", "path")
  expect_true("notes/index.md" %in% paths)
  expect_false("functions/big.md" %in% paths)
  expect_lte(sum(nchar(vapply(docs, `[[`, "", "text"), type = "bytes")), 1000)
})

test_that("non-R source is embedded only when code_languages asks for it", {
  s <- local_site()
  code <- .embedded_code(s$cfg)
  expect_length(code, 1L)
  expect_equal(code[[1]]$path, "scripts/a.py")
  expect_equal(code[[1]]$language, "python")
  expect_match(code[[1]]$text, "def f(x)", fixed = TRUE)
  none <- build_site_config(s$tmp, code_dirs = "scripts")
  expect_length(.embedded_code(none), 0L)
})

test_that("the generated WASM page carries the docs and the code", {
  s <- local_site()
  data <- list(targets = list(), functions = list(), edges = list())
  out <- suppressMessages(generate_wasm_viewer(data, s$cfg, "T"))
  html <- paste(readLines(out, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  expect_match(html, '"docs":[', fixed = TRUE)
  expect_match(html, '"path":"notes/index.md"', fixed = TRUE)
  expect_match(html, '"language":"python"', fixed = TRUE)
})

test_that("the WASM page runs the pinned prerelease and degrades without the extensions", {
  w <- .load_template("wasm_analytics.html")
  expect_false(grepl("duckdb-wasm@1.32.0", w, fixed = TRUE))
  expect_match(w, "duckdb-wasm@' + WASM_VERSION", fixed = TRUE)
  expect_match(w, "const WASM_VERSION = '1.33.1-dev129.0'", fixed = TRUE)
  # Each extension is loaded inside try/catch: a browser that cannot load one
  # simply has no tables for it.
  expect_match(w, "await loadExt('markdown')", fixed = TRUE)
  expect_match(w, "await loadExt('sitting_duck')", fixed = TRUE)
  expect_match(w, "extension unavailable in this browser", fixed = TRUE)
  # The code explorer is hidden until sitting_duck has loaded.
  expect_match(w, 'id="code-qs" style="display:none"', fixed = TRUE)
  expect_match(w, "code_calls:`SELECT c.file,f.name AS caller", fixed = TRUE)
})
