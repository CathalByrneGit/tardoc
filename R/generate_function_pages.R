# R/generate_function_pages.R

#' Generate markdown pages for every R function
#'
#' Writes one `.md` file per function into `cfg$functions_dir`. Roxygen docs
#' and source code are inside the `<!-- tardoc:generated -->` block and
#' updated on every run.
#'
#' @param cfg A site config list.
#' @return A character vector of function names, invisibly.
#' @export
generate_all_function_pages <- function(cfg) {
  r_files    <- .function_r_files(cfg)
  func_names <- character()
  # A rerun without code_languages must not leave the last run's index behind.
  if (!length(cfg$code_languages))
    unlink(file.path(cfg$site_path, "functions_foreign.json"))

  for (file in r_files) {
    # One parse gives both the names and their verbatim source. This used to
    # be a regex for discovery plus a source() and deparse() for the body:
    # the regex only matched `name <- function` at column one, and deparse
    # showed R's reconstruction of the parsed object, which has had every
    # comment stripped out of it. Nothing here executes the file, and by default
    # neither does the roxygen pass in get_fn_docs() below: it documents against
    # an environment holding only the file's function definitions (see
    # .definitions_env()). Only with `run_r_code = TRUE` is the file sourced, and
    # its top-level code runs once per file.
    defs <- .file_functions(file)

    for (func_name in names(defs)) {
      message("  Function: ", func_name)

      fun_code <- defs[[func_name]]$text

      docs_md <- suppressWarnings(get_fn_docs(func_name, file,
                                              run_code = isTRUE(cfg$run_r_code)))
      if (is.null(docs_md)) docs_md <- .no_roxygen_msg()

      repo_href <- .function_repo_link(func_name, file, cfg,
                                       line = defs[[func_name]]$start)

      # The code is always shown. With a repo_url the heading also links to
      # the file on the forge -- but as an addition: this used to replace the
      # code with the link, so any project that set repo_url (as CI does)
      # published function pages with a Source heading and nothing under it.
      defined_in <- if (!is.null(repo_href)) {
        paste0("[`", basename(file), "`](", repo_href, ")")
      } else {
        paste0("`", basename(file), "`")
      }
      source_section <- paste0(
        "## Source\n\n",
        "Defined in ", defined_in, "\n\n",
        "```r\n", fun_code, "\n```\n"
      )

      generated_block <- paste0(
        "## Documentation\n\n",
        docs_md, "\n\n",
        source_section
      )

      out_path <- file.path(cfg$functions_dir, paste0(func_name, ".md"))
      .write_generated_md(
        path             = out_path,
        title_line       = paste0("# Function: `", func_name, "`"),
        description      = NA_character_,
        generated_block  = generated_block
      )

      func_names <- c(func_names, func_name)
    }
  }

  # Opt-in: functions in other languages, parsed with tree-sitter.
  if (length(cfg$code_languages))
    func_names <- c(func_names, .generate_foreign_function_pages(cfg, taken = func_names))

  message(length(func_names), " function pages written.")
  invisible(func_names)
}

# The placeholder a function page carries when it has no roxygen block. Named
# so the viewer's documentation-coverage count looks for the same text the page
# writer produces, rather than a copy that could drift.
.no_roxygen_msg <- function() "_No roxygen documentation found._"

# ---- repo / line-number helpers ---------------------------------------------

#' Find the line where a function is defined in an R file
#' @keywords internal
.find_function_line <- function(func_name, r_file) {
  if (!file.exists(r_file)) return(NULL)
  lines   <- .read_lines_utf8(r_file)
  pattern <- paste0("^", func_name, "\\s*(<-|=)\\s*function")
  hits    <- grep(pattern, lines, perl = TRUE)
  if (length(hits) == 0) return(NULL)
  hits[1L]
}

#' Build a repo source link for a function
#' @param func_name Function name.
#' @param r_file Path to the R file defining it.
#' @param cfg A site config list; `repo_url` decides whether there is a link.
#' @param line Optional definition line; looked up when `NULL`.
#' @return A URL string, or `NULL` when `cfg$repo_url` is unset.
#' @keywords internal
.function_repo_link <- function(func_name, r_file, cfg, line = NULL) {
  if (is.null(cfg$repo_url)) return(NULL)
  # Relative to the project, not "R/<basename>": a function in R/ingest/read.R
  # linked to a file that does not exist.
  proj <- sub("/+$", "", cfg$project_path)
  rf   <- normalizePath(r_file, winslash = "/", mustWork = FALSE)
  rel  <- if (startsWith(rf, paste0(proj, "/"))) {
    substring(rf, nchar(proj) + 2L)
  } else {
    paste0("R/", basename(r_file))
  }
  # The parsed start line is exact; the regex only finds column-one
  # definitions, so it is the fallback rather than the first choice.
  if (is.null(line)) line <- .find_function_line(func_name, r_file)
  href <- paste0(cfg$repo_url, rel,
                 if (!is.null(line)) paste0("#L", line) else "")
  href
}
