# tests/testthat/test-foreign_code.R
#
# code_languages: functions in other languages, found with tree-sitter
# (sitting_duck). The parsing tests skip where the extension cannot be
# installed; the rest run everywhere.

skip_if_no_sitting_duck <- function() {
  skip_on_cran()
  skip_on_os("windows")   # community extensions: see test-db-extensions.R
  skip_if_not_installed("duckdb")
  skip_if_not_installed("DBI")
  con <- .sitting_duck_connection()
  if (is.null(con)) skip("the sitting_duck extension is not available here")
  DBI::dbDisconnect(con, shutdown = TRUE)
}

local_polyglot <- function(env = parent.frame(), languages = c("python", "javascript")) {
  tmp <- withr::local_tempdir(.local_envir = env)
  tmp <- normalizePath(tmp, winslash = "/")
  dir.create(file.path(tmp, "R")); dir.create(file.path(tmp, "scripts"))
  writeLines(c("#' Clean it", "#' @param x data", "clean <- function(x) x"),
             file.path(tmp, "R", "f.R"))
  writeLines(c("import pandas as pd", "",
               "# Reads the logger export.",
               "def read_export(path):",
               "    \"\"\"Read a logger CSV.", "", "    Returns a DataFrame.", "    \"\"\"",
               "    return pd.read_csv(path)", "",
               "def clean(df):", "    return df.dropna()", "",
               "class Model:", "    # Fits a line per station.",
               "    def fit(self, df):", "        def helper(): pass", "        return df"),
             file.path(tmp, "scripts", "etl.py"))
  writeLines(c("/**", " * Formats a station id.", " */",
               "function fmt(id) { return id; }"),
             file.path(tmp, "scripts", "util.js"))
  cfg <- build_site_config(tmp, code_dirs = c("R", "scripts"), code_languages = languages)
  setup_site_dirs(cfg)
  list(cfg = cfg, tmp = tmp)
}

test_that("code_languages is checked, case-insensitively, and defaults to none", {
  expect_identical(.check_code_languages(NULL), character())
  expect_identical(.check_code_languages(c("Python", "python", "GO")), c("python", "go"))
  expect_error(.check_code_languages("cobol"), "Unsupported code_languages: cobol")
  expect_error(.check_code_languages("cobol"), "python")      # says what is supported
  expect_identical(build_site_config(tempdir())$code_languages, character())
})

test_that("only files of the requested languages are picked up", {
  p <- local_polyglot()
  py <- .foreign_files(build_site_config(p$tmp, code_dirs = "scripts", code_languages = "python"))
  expect_equal(basename(py), "etl.py")
  expect_equal(unname(names(py)), "python")
  both <- .foreign_files(p$cfg)
  expect_setequal(basename(both), c("etl.py", "util.js"))
  none <- .foreign_files(build_site_config(p$tmp, code_dirs = "scripts"))
  expect_length(none, 0L)
})

test_that(".foreign_doc reads a leading comment, a JSDoc block and a docstring", {
  expect_equal(.foreign_doc(c("# Reads it.", "# Twice.", "def f(): pass"), 3L, 3L, "ruby"),
               "Reads it.\nTwice.")
  expect_equal(.foreign_doc(c("/**", " * Formats an id.", " */", "function f() {}"), 4L, 4L, "javascript"),
               "Formats an id.")
  expect_equal(.foreign_doc(c("/// Doubles.", "fn d() {}"), 2L, 2L, "rust"), "Doubles.")
  expect_equal(.foreign_doc(c("-- adds", "function add() end"), 2L, 2L, "lua"), "adds")
  py <- c("def f(a,", "      b):", "    \"\"\"One line.\"\"\"", "    return a")
  expect_equal(.foreign_doc(py, 1L, 4L, "python"), "One line.")
  expect_equal(.foreign_doc(c("x = 1", "def f(): pass"), 2L, 2L, "python"), "")
})

test_that("nothing is parsed, and nothing needs duckdb, unless asked", {
  tmp <- withr::local_tempdir(); cfg <- build_site_config(tmp); setup_site_dirs(cfg)
  local_mocked_bindings(.sitting_duck_connection = function() stop("must not be called"))
  expect_no_error(.generate_foreign_function_pages(cfg))
  expect_false(file.exists(file.path(cfg$site_path, "functions_foreign.json")))
})

test_that("an unavailable extension skips non-R code instead of failing the run", {
  p <- local_polyglot()
  local_mocked_bindings(.sitting_duck_connection = function() NULL)
  expect_length(.foreign_functions(p$cfg), 0L)
  expect_no_error(suppressMessages(generate_all_function_pages(p$cfg)))
  expect_true(file.exists(file.path(p$cfg$functions_dir, "clean.md")))   # R still documented
})

test_that("functions in other languages get pages, with clashes, methods and nesting handled", {
  skip_if_no_sitting_duck()
  p <- local_polyglot()
  names <- suppressMessages(generate_all_function_pages(p$cfg))
  expect_true(all(c("clean", "read_export", "fmt", "Model.fit") %in% names))
  # `clean` exists in R and in etl.py: the Python one is prefixed with its file.
  expect_true("etl.clean" %in% names)
  # A function nested inside another is an implementation detail.
  expect_false("helper" %in% names)
  expect_false("Model.fit.helper" %in% names)

  page <- paste(readLines(file.path(p$cfg$functions_dir, "read_export.md")), collapse = "\n")
  expect_match(page, "Read a logger CSV.", fixed = TRUE)
  expect_match(page, "```python", fixed = TRUE)
  expect_match(page, "return pd.read_csv(path)", fixed = TRUE)
  # The R function's page is still R.
  expect_match(paste(readLines(file.path(p$cfg$functions_dir, "clean.md")), collapse = "\n"),
               "```r", fixed = TRUE)
})

test_that("the other outputs describe a non-R function too", {
  skip_if_no_sitting_duck()
  p <- local_polyglot()
  names <- suppressMessages(generate_all_function_pages(p$cfg))
  s <- .function_summary("fmt", p$cfg)
  expect_equal(s$description, "Formats a station id.")
  expect_equal(s$source_file, "util.js")
  expect_equal(.function_summary("clean", p$cfg)$source_file, "f.R")   # R unchanged

  suppressMessages(generate_search_index(mock_targets_data(), names, p$cfg))
  idx <- jsonlite::fromJSON(file.path(p$cfg$site_path, "search_index.json"),
                            simplifyVector = FALSE)
  fmt <- Filter(function(f) f$name == "fmt", idx$functions)[[1]]
  expect_equal(fmt$source_file, "util.js")
  expect_equal(fmt$description, "Formats a station id.")
})

test_that("a rerun without code_languages forgets the other-language functions", {
  skip_if_no_sitting_duck()
  p <- local_polyglot()
  suppressMessages(generate_all_function_pages(p$cfg))
  expect_true(file.exists(file.path(p$cfg$site_path, "functions_foreign.json")))
  plain <- build_site_config(p$tmp, code_dirs = c("R", "scripts"))
  suppressMessages(generate_all_function_pages(plain))
  expect_false(file.exists(file.path(plain$site_path, "functions_foreign.json")))
  expect_equal(.function_summary("fmt", plain)$description, "")
})

test_that("an undocumented non-R function counts as undocumented in the coverage", {
  skip_if_no_sitting_duck()
  p <- local_polyglot()
  suppressMessages(generate_all_function_pages(p$cfg))
  page <- paste(readLines(file.path(p$cfg$functions_dir, "etl.clean.md")), collapse = "\n")
  expect_match(page, .no_doc_comment_msg(), fixed = TRUE)
})
