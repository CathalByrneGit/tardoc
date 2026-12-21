# tests/testthat/test-no-interference.R
#
# tardoc runs inside people's projects, next to their targets store. The one
# promise that matters most: documenting a pipeline must not change it. Every
# file outside tardoc's own output is hashed before and after.

snapshot_files <- function(root) {
  f <- list.files(root, recursive = TRUE, all.files = TRUE, full.names = TRUE)
  data.frame(path = substring(f, nchar(root) + 2L),
             md5 = unname(tools::md5sum(f)), mtime = as.numeric(file.mtime(f)),
             stringsAsFactors = FALSE)
}

changed_files <- function(before, after) {
  m <- merge(before, after, by = "path", all = TRUE, suffixes = c(".a", ".b"))
  m$path[is.na(m$md5.a) | is.na(m$md5.b) | m$md5.a != m$md5.b | m$mtime.a != m$mtime.b]
}

local_pipeline <- function(env = parent.frame()) {
  skip_on_cran()
  skip_if_not_installed("targets")
  root <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
  dir.create(file.path(root, "R"))
  writeLines(c("#' Double it", "#' @param x A number", "double <- function(x) x * 2"),
             file.path(root, "R", "f.R"))
  writeLines(c("library(targets)", "tar_source('R')",
               "list(tar_target(a, 1), tar_target(b, double(a)))"),
             file.path(root, "_targets.R"))
  withr::local_dir(root, .local_envir = env)
  root
}

test_that("documenting a built pipeline changes nothing outside tardoc's own files", {
  root <- local_pipeline()
  suppressMessages(targets::tar_make(callr_function = NULL, reporter = "silent"))
  before <- snapshot_files(root)
  suppressMessages(document_targets(root, check_outdated = TRUE))
  after  <- snapshot_files(root)
  touched <- changed_files(before, after)
  # tardoc may create its own folder and the llms.txt it writes at the root.
  own <- grepl("^tardoc/|^llms\\.txt$", touched)
  expect_equal(touched[!own], character(0))
  # ...and in particular the store, the code and the targets file are untouched.
  expect_false(any(grepl("^_targets/|^R/|^_targets\\.R$", touched)))
  # A second run is no different.
  suppressMessages(document_targets(root, check_outdated = TRUE))
  expect_false(any(grepl("^_targets/|^R/|^_targets\\.R$",
                         changed_files(after, snapshot_files(root)))))
})

test_that("previewing values reads the store but changes nothing in it", {
  root <- local_pipeline()
  suppressMessages(targets::tar_make(callr_function = NULL, reporter = "silent"))
  before <- snapshot_files(root)
  suppressMessages(document_targets(root, check_outdated = FALSE, previews = TRUE))
  touched <- changed_files(before, snapshot_files(root))
  expect_false(any(grepl("^_targets/|^R/|^_targets\\.R$", touched)))
  # ...and the value really did reach the page.
  html <- paste(readLines(file.path(root, "tardoc", "viewer.html"), warn = FALSE),
                collapse = "\n")
  expect_match(html, '"b":{"kind":"vector"', fixed = TRUE)
})

test_that("documenting a pipeline that has never been run does not create a store", {
  root <- local_pipeline()
  expect_false(dir.exists(file.path(root, "_targets")))
  suppressMessages(document_targets(root, check_outdated = TRUE))
  expect_false(dir.exists(file.path(root, "_targets")))
})

test_that("notes a person wrote are never overwritten", {
  root <- local_pipeline()
  suppressMessages(document_targets(root, check_outdated = FALSE))
  note <- file.path(root, "tardoc", "notes", "targets", "a.md")
  writeLines(c("# My note on a", "", "Written by me."), note)
  suppressMessages(document_targets(root, check_outdated = FALSE))
  expect_equal(readLines(note), c("# My note on a", "", "Written by me."))
})

# How many times a top-level statement in an R/ file has run, counted by what it
# appends to a file. Where it ran from tells us who ran it.
runs <- function(root) {
  f <- file.path(root, "RUN_COUNT.txt")
  if (file.exists(f)) length(readLines(f)) else 0L
}
add_counter <- function(root) {
  cat('\ncat("x\\n", file = file.path(getwd(), "RUN_COUNT.txt"), append = TRUE)\n',
      'options(tardoc_test_r_flag = "r")\n',
      'never_called <- function() writeLines("x", "NEVER_CALLED.txt")\n',
      file = file.path(root, "R", "f.R"), append = TRUE)
}

test_that("tardoc reads R/ files without running them; only _targets.R runs", {
  root <- local_pipeline()
  withr::defer(options(tardoc_test_r_flag = NULL))
  add_counter(root)
  # A _targets.R that does not load R/ at all: nothing else could run the file.
  tr <- readLines(file.path(root, "_targets.R"))
  writeLines(tr[!grepl("tar_source", tr)], file.path(root, "_targets.R"))

  suppressMessages(document_targets(root, check_outdated = FALSE))

  # tardoc did not run the file: no statement at its top level happened...
  expect_equal(runs(root), 0L)
  expect_null(getOption("tardoc_test_r_flag"))
  # ...nor the function that is only defined, and the documentation is still there.
  expect_false(file.exists(file.path(root, "NEVER_CALLED.txt")))
  page <- paste(readLines(file.path(root, "tardoc", "functions", "double.md")), collapse = "\n")
  expect_match(page, "Double it", fixed = TRUE)

  # Opting in makes tardoc source the file: once, in this session.
  suppressMessages(document_targets(root, check_outdated = FALSE, run_r_code = TRUE))
  expect_equal(runs(root), 1L)
  expect_equal(getOption("tardoc_test_r_flag"), "r")
  expect_false(file.exists(file.path(root, "NEVER_CALLED.txt")))
})

test_that("a _targets.R that tar_source()s R/ runs it in a separate process, not this session", {
  root <- local_pipeline()                       # its _targets.R calls tar_source('R')
  withr::defer(options(tardoc_test_r_flag = NULL))
  add_counter(root)

  suppressMessages(document_targets(root, check_outdated = FALSE))
  by_targets <- runs(root)
  # That is targets' doing, as in every targets command: it happens...
  expect_gt(by_targets, 0L)
  # ...in a subprocess, so it cannot change this session.
  expect_null(getOption("tardoc_test_r_flag"))

  # tardoc adds nothing to it by default; run_r_code = TRUE adds exactly one run.
  suppressMessages(document_targets(root, check_outdated = FALSE))
  expect_equal(runs(root), 2L * by_targets)
  before <- runs(root)
  suppressMessages(document_targets(root, check_outdated = FALSE, run_r_code = TRUE))
  expect_equal(runs(root) - before, by_targets + 1L)
})
