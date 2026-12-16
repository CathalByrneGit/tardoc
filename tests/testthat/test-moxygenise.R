# tests/testthat/test-moxygenise.R

# ---- .list_r_files ----------------------------------------------------------

test_that(".list_r_files finds R files recursively", {
  tmp <- withr::local_tempdir()
  dir.create(file.path(tmp, "sub"), recursive = TRUE)
  file.create(file.path(tmp, "a.R"))
  file.create(file.path(tmp, "sub", "b.R"))
  file.create(file.path(tmp, "notes.txt"))

  result <- tardoc:::.list_r_files(tmp)
  expect_length(result, 2)
  expect_true(all(endsWith(result, ".R")))
})

test_that(".list_r_files errors on non-existent path", {
  expect_error(tardoc:::.list_r_files("/does/not/exist"))
})

# ---- .file_to_rd ------------------------------------------------------------

test_that(".file_to_rd returns named list of Rd strings", {
  tmp  <- withr::local_tempdir()
  path <- write_mock_r_file(tmp)
  result <- tardoc:::.file_to_rd(path)
  expect_type(result, "list")
  expect_true(length(result) >= 1)
  expect_true(all(endsWith(names(result), ".Rd")))
})

test_that(".file_to_rd only documents functions with roxygen comments", {
  tmp  <- withr::local_tempdir()
  path <- write_mock_r_file(tmp)
  result <- tardoc:::.file_to_rd(path)
  expect_true("add.Rd" %in% names(result))
  expect_false("internal_helper.Rd" %in% names(result))
})

# ---- get_fn_docs ------------------------------------------------------------

test_that("get_fn_docs returns a string for a documented function", {
  tmp  <- withr::local_tempdir()
  path <- write_mock_r_file(tmp)
  result <- get_fn_docs("add", path)
  expect_type(result, "character")
  expect_true(nchar(result) > 0)
})

test_that("get_fn_docs returns NULL with a warning for undocumented function", {
  tmp  <- withr::local_tempdir()
  path <- write_mock_r_file(tmp)
  expect_warning(
    result <- get_fn_docs("internal_helper", path),
    "no roxygen docs"
  )
  expect_null(result)
})

test_that("get_fn_docs warning lists available topics", {
  tmp  <- withr::local_tempdir()
  path <- write_mock_r_file(tmp)
  expect_warning(get_fn_docs("nonexistent_fn", path), "add.Rd")
})

test_that("get_fn_docs output contains function name", {
  tmp  <- withr::local_tempdir()
  path <- write_mock_r_file(tmp)
  result <- get_fn_docs("add", path)
  expect_match(result, "add")
})

# ---- moxygenise_file --------------------------------------------------------

test_that("moxygenise_file writes Rd for documented function", {
  tmp     <- withr::local_tempdir()
  r_path  <- write_mock_r_file(tmp)
  man_dir <- file.path(tmp, "man")
  dir.create(man_dir)
  moxygenise_file(r_path, man_dir)
  expect_true(file.exists(file.path(man_dir, "add.Rd")))
})

test_that("moxygenise_file does not write Rd for undocumented function", {
  tmp     <- withr::local_tempdir()
  r_path  <- write_mock_r_file(tmp)
  man_dir <- file.path(tmp, "man")
  dir.create(man_dir)
  moxygenise_file(r_path, man_dir)
  expect_false(file.exists(file.path(man_dir, "internal_helper.Rd")))
})

# ---- moxygenise (whole directory) -------------------------------------------

test_that("moxygenise writes Rd files for all documented functions", {
  tmp     <- withr::local_tempdir()
  r_dir   <- file.path(tmp, "R")
  man_dir <- file.path(tmp, "man")
  write_mock_r_file(r_dir, "helpers.R")
  dir.create(man_dir)
  moxygenise(r_dir, man_dir)
  expect_true(file.exists(file.path(man_dir, "add.Rd")))
})

# ---- reading without running ------------------------------------------------
#
# By default a file is read, not run: only its `name <- function(...)`
# definitions are evaluated, which creates closures and executes nothing.

write_hostile <- function(dir, flag) {
  path <- file.path(dir, "hostile.R")
  writeLines(c(
    "#' Plain function",
    "#' @param x A number",
    "#' @return x back",
    "plain <- function(x) x",
    "",
    sprintf("options(%s = \"ran\")", flag),
    sprintf("writeLines(\"x\", file.path(%s, \"SIDE_EFFECT.txt\"))", deparse(normalizePath(dir, winslash = "/"))),
    "",
    "make_adder <- function(n) function(x) x + n",
    "",
    "#' Built by a factory",
    "#' @param x A number",
    "made <- make_adder(1)",
    "",
    "#' A lambda",
    "#' @param x A number",
    "lam <- \\(x) x + 1",
    "",
    "#' Assigned with equals",
    "#' @param x A number",
    "eq = function(x) x"), path)
  normalizePath(path)
}

test_that("the default reads a file without running it", {
  tmp  <- withr::local_tempdir()
  flag <- "tardoc_test_static_flag"
  withr::defer(options(tardoc_test_static_flag = NULL))
  path <- write_hostile(tmp, flag)
  rd <- suppressWarnings(tardoc:::.file_to_rd(path))
  expect_null(getOption(flag))
  expect_false(file.exists(file.path(tmp, "SIDE_EFFECT.txt")))
  # Plain definitions -- `<-`, `=` and a lambda -- are documented.
  expect_true(all(c("plain.Rd", "lam.Rd", "eq.Rd") %in% names(rd)))
})

test_that("an object built by a call is not documented in the default mode, and is when run", {
  tmp  <- withr::local_tempdir()
  flag <- "tardoc_test_static_flag2"
  withr::defer(options(tardoc_test_static_flag2 = NULL))
  path <- write_hostile(tmp, flag)
  expect_false("made.Rd" %in% names(suppressWarnings(tardoc:::.file_to_rd(path))))
  rd <- suppressWarnings(tardoc:::.file_to_rd(path, run_code = TRUE))
  expect_true("made.Rd" %in% names(rd))
  expect_equal(getOption(flag), "ran")                 # and now the file did run
  expect_true(file.exists(file.path(tmp, "SIDE_EFFECT.txt")))
})

test_that("reading and running give the same Rd for ordinary documented functions", {
  tmp  <- withr::local_tempdir()
  path <- write_mock_r_file(tmp)
  expect_identical(tardoc:::.file_to_rd(path), tardoc:::.file_to_rd(path, run_code = TRUE))
})

test_that(".definitions_env holds only the function definitions, and survives a broken file", {
  tmp <- withr::local_tempdir()
  f <- file.path(tmp, "a.R")
  writeLines(c("a <- function(x) x", "b = function(y) y", "k <- 3", "stop('never')",
               "d <- \\(z) z"), f)
  env <- tardoc:::.definitions_env(f)
  expect_setequal(ls(env), c("a", "b", "d"))
  expect_true(is.function(env$a))
  writeLines("a <- function(x {", f)             # does not parse
  expect_length(ls(tardoc:::.definitions_env(f)), 0L)
})

test_that("roxygen tags that run code are dropped in the default mode", {
  tmp <- withr::local_tempdir()
  f <- file.path(tmp, "e.R")
  out <- file.path(tmp, "EVAL_RAN.txt")
  writeLines(c("#' Has an eval tag",
               "#' @param x A number",
               sprintf("#' @eval writeLines(\"x\", %s)", deparse(normalizePath(tmp, winslash = "/", mustWork = FALSE))),
               "#'   continued onto a second line",
               "#' @return x",
               "f <- function(x) x"), f)
  expect_message(path <- tardoc:::.without_eval_tags(f), "skipped")
  txt <- readLines(path)
  expect_false(any(grepl("@eval", txt)))
  expect_false(any(grepl("continued onto", txt)))
  expect_true(any(grepl("@return x", txt)))             # the next tag survives
  expect_identical(readLines(f)[3] != "", TRUE)         # the original is untouched
  # A file with no such tag is used as it is.
  g <- file.path(tmp, "g.R"); writeLines(c("#' Fine", "g <- function() 1"), g)
  expect_identical(tardoc:::.without_eval_tags(g), g)
})

test_that("the docs cache keeps the two modes apart", {
  tmp  <- withr::local_tempdir()
  path <- write_mock_r_file(tmp)
  a <- tardoc:::.file_to_rd_cached(path, run_code = FALSE)
  b <- tardoc:::.file_to_rd_cached(path, run_code = TRUE)
  keys <- ls(tardoc:::.rd_cache)
  expect_true(any(grepl(" static$", keys)) && any(grepl(" run$", keys)))
})
