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

test_that("what documenting runs: top-level code, not function bodies; R/ here, _targets.R apart", {
  root <- local_pipeline()
  withr::defer(options(tardoc_test_r_flag = NULL, tardoc_test_targets_flag = NULL))
  # A top-level statement in an R/ file, and a function that is only defined.
  cat('\noptions(tardoc_test_r_flag = "r")\n',
      'never_called <- function() writeLines("x", "NEVER_CALLED.txt")\n',
      file = file.path(root, "R", "f.R"), append = TRUE)
  # A top-level statement in _targets.R.
  tr <- readLines(file.path(root, "_targets.R"))
  writeLines(c('options(tardoc_test_targets_flag = "t")', tr), file.path(root, "_targets.R"))

  suppressMessages(document_targets(root, check_outdated = FALSE))

  # The files in R/ are sourced in this session, so what they set is still set...
  expect_equal(getOption("tardoc_test_r_flag"), "r")
  # ...while _targets.R is evaluated in a separate process, which cannot reach here.
  expect_null(getOption("tardoc_test_targets_flag"))
  # A function that is defined but never called is never run.
  expect_false(file.exists(file.path(root, "NEVER_CALLED.txt")))
})
