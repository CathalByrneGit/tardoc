# R/moxygenise.R

#' Generate Rd documentation from roxygen comments (whole directory)
#'
#' @param codepath Character. Path to directory containing R source files.
#' @param manpath  Character. Path to directory where `.Rd` files will be saved.
#' @param run_code Logical. `FALSE` (the default) reads each file without running
#'   it: only its `name <- function(...)` definitions are evaluated, which
#'   creates the functions and runs nothing. `TRUE` sources the whole file, so
#'   its top-level code runs; needed only to document objects that are built by
#'   a call (a function factory, a decorator).
#' @return Invisibly `NULL`.
#' @export
moxygenise <- function(codepath, manpath, run_code = FALSE) {
  .write_rd(.dir_to_rd(codepath, run_code), manpath)
}

#' Generate Rd documentation from a single R script
#'
#' @param file    Character. Path to a single `.R` source file.
#' @param manpath Character. Path to directory where `.Rd` files will be saved.
#' @param run_code Logical. See [moxygenise()]. Default `FALSE`.
#' @return Invisibly `NULL`.
#' @export
moxygenise_file <- function(file, manpath, run_code = FALSE) {
  .write_rd(.file_to_rd(normalizePath(file, mustWork = TRUE), run_code), manpath)
}

#' Get roxygen docs for a single function as a markdown string
#'
#' Nothing is written to disk. The result can be embedded directly into a
#' vignette string, printed, or passed to any downstream function.
#'
#' By default the file is read, not run: see `run_code`.
#'
#' @param fn_name Character. Function name (without `.Rd`).
#' @param file    Character. Path to the `.R` file that defines `fn_name`.
#' @param run_code Logical. `FALSE` (the default) evaluates only the file's
#'   `name <- function(...)` definitions, so no top-level code in it runs.
#'   `TRUE` sources the whole file; see [moxygenise()].
#' @return A markdown string, or `NULL` (with a warning) if not found.
#' @export
get_fn_docs <- function(fn_name, file, run_code = FALSE) {
  rd_codes <- .file_to_rd_cached(normalizePath(file, mustWork = TRUE), run_code)

  target <- paste0(fn_name, ".Rd")
  if (!target %in% names(rd_codes)) {
    warning(
      "'", fn_name, "' has no roxygen docs in ", basename(file), ". ",
      "Available: ", paste(names(rd_codes), collapse = ", ")
    )
    return(NULL)
  }

  # Write to a temp file so Rd2md::read_rdfile() can parse it properly
  tmp <- tempfile(fileext = ".Rd")
  on.exit(unlink(tmp), add = TRUE)
  .write_lines_utf8(c("\\encoding{UTF-8}", rd_codes[[target]]), tmp)

  rd <- Rd2md::read_rdfile(tmp)
  Rd2md::as_markdown(rd)
}

# ---- private ----------------------------------------------------------------

.list_r_files <- function(path) {
  path <- normalizePath(path, mustWork = TRUE)
  file.path(path, list.files(path, pattern = "\\.R$", recursive = TRUE))
}

# Rd for a file's roxygen blocks costs a full roxygen parse, and every
# function in the file asked for it again -- three times each in a normal run
# (function page, search index, analytics), so 60 functions in one file took
# 89 seconds. Keyed on the file's content, so an edit is never served stale.
.rd_cache <- new.env(parent = emptyenv())

.file_to_rd_cached <- function(file, run_code = FALSE) {
  # The mode is part of the key: the same file gives different Rd when run.
  key <- paste(file, unname(tools::md5sum(file)), if (isTRUE(run_code)) "run" else "static")
  hit <- .rd_cache[[key]]
  if (is.null(hit)) {
    hit <- .file_to_rd(file, run_code)
    assign(key, hit, envir = .rd_cache)
  }
  hit
}

# Roxygen needs an environment holding the objects it documents. The default,
# roxygen2::env_file(), sources the whole file -- so every top-level statement in
# a project's R/ runs, in the caller's own session: a database connection, a
# download, setwd(), options(), library(). By default tardoc builds the
# environment itself instead (.definitions_env()), and strips the roxygen tags
# that run code (.without_eval_tags()). `run_code = TRUE` restores the old
# behaviour, for the objects only running the file can build.
.file_to_rd <- function(file, run_code = FALSE) {
  if (isTRUE(run_code)) {
    env  <- roxygen2::env_file(file)
    path <- file
    quiet <- identity
  } else {
    env  <- .definitions_env(file)
    path <- .without_eval_tags(file)
    # A block whose object is built by a call (not a plain definition) has
    # nothing to attach to, and roxygen says so; that is expected here.
    quiet <- suppressMessages
  }
  quiet({
    blocks <- roxygen2::parse_file(path, env)
    topics <- roxygen2::roclet_process(roxygen2::rd_roclet(), blocks, env, dirname(file))
  })
  purrr::flatten(lapply(topics, format))
}

#' The functions a file defines, without running the file
#'
#' Evaluates only the right-hand side of each top-level `name <- function(...)`
#' (also `=`, `<<-` and `\\(x)` lambdas): a `function` expression, which creates a
#' closure and runs nothing -- not its body, not its default arguments. Every
#' other top-level statement is left alone. The result is the environment
#' roxygen documents against.
#'
#' @param file Path to an `.R` file.
#' @return An environment holding the file's literal function definitions. Empty
#'   if the file does not parse.
#' @keywords internal
.definitions_env <- function(file) {
  env   <- new.env(parent = globalenv())
  exprs <- tryCatch(parse(file, keep.source = TRUE), error = function(e) expression())
  for (e in exprs) {
    nm <- .assigned_function_name(e)
    if (!is.null(nm)) assign(nm, eval(e[[3L]], env), envir = env)
  }
  env
}

#' A copy of a file with the roxygen tags that run code removed
#'
#' `@eval`, `@evalRd` and `@evalNamespace` evaluate R code when roxygen processes
#' them. In the default mode that would run code from the file, so the tag and its
#' continuation lines are dropped (and a message says so). The file itself is
#' not touched.
#'
#' @param file Path to an `.R` file.
#' @return `file` itself when it has no such tag, else the path of a sanitised
#'   copy in a temporary folder.
#' @keywords internal
.without_eval_tags <- function(file) {
  lines <- .read_lines_utf8(file)
  tag   <- grepl("^\\s*#'\\s*@eval(Rd|Namespace)?\\b", lines)
  if (!any(tag)) return(file)
  keep <- rep(TRUE, length(lines))
  for (i in which(tag)) {
    keep[i] <- FALSE
    j <- i + 1L
    # continuation lines: still roxygen comment, but not the next tag
    while (j <= length(lines) && grepl("^\\s*#'", lines[j]) &&
           !grepl("^\\s*#'\\s*@", lines[j])) { keep[j] <- FALSE; j <- j + 1L }
  }
  message("  ", basename(file), ": ", sum(tag), " roxygen @eval tag(s) skipped ",
          "(they run code; use run_r_code = TRUE to allow)")
  dir <- tempfile("tardoc-static-"); dir.create(dir)
  out <- file.path(dir, basename(file))
  .write_lines_utf8(lines[keep], out)
  out
}

.dir_to_rd <- function(codepath, run_code = FALSE) {
  purrr::flatten(lapply(.list_r_files(codepath), .file_to_rd, run_code = run_code))
}

.write_rd <- function(rd_codes, manpath) {
  mapply(function(text, topic) {
    message("  Rd: ", topic)
    .write_lines_utf8(text, file.path(manpath, topic))
  }, rd_codes, names(rd_codes))
  invisible(NULL)
}
