# R/foreign_code.R
#
# Functions written in other languages, found with tree-sitter.
#
# A targets pipeline is R, but its code is not always: a Python script run
# through reticulate or system2(), a SQL-adjacent helper in Go, a shell step.
# Opt in with `code_languages = "python"` and the files of those languages in
# the code directories are parsed with the `sitting_duck` DuckDB extension
# (tree-sitter grammars) and each function gets a page like an R function's:
# its leading comment or docstring, and its verbatim source.
#
# Off by default, and it needs `duckdb` plus a one-off download of the
# extension, so a pipeline that has no such code pays nothing for it.

# language -> file extensions and comment style
.code_languages <- function() {
  list(
    python     = list(ext = "py",                           style = "hash"),
    ruby       = list(ext = "rb",                           style = "hash"),
    bash       = list(ext = c("sh", "bash"),                style = "hash"),
    javascript = list(ext = c("js", "mjs", "cjs"),          style = "slash"),
    typescript = list(ext = "ts",                           style = "slash"),
    tsx        = list(ext = "tsx",                          style = "slash"),
    java       = list(ext = "java",                         style = "slash"),
    c          = list(ext = c("c", "h"),                    style = "slash"),
    cpp        = list(ext = c("cpp", "cc", "cxx", "hpp"),   style = "slash"),
    csharp     = list(ext = "cs",                           style = "slash"),
    go         = list(ext = "go",                           style = "slash"),
    rust       = list(ext = "rs",                           style = "slash"),
    php        = list(ext = "php",                          style = "slash"),
    kotlin     = list(ext = c("kt", "kts"),                 style = "slash"),
    swift      = list(ext = "swift",                        style = "slash"),
    dart       = list(ext = "dart",                         style = "slash"),
    zig        = list(ext = "zig",                          style = "slash"),
    lua        = list(ext = "lua",                          style = "dash")
  )
}

#' Check a `code_languages` argument
#'
#' @param x `NULL` or a character vector of language names.
#' @return A lower-case character vector (empty for `NULL`); an error naming
#'   the supported languages when one is not known.
#' @keywords internal
.check_code_languages <- function(x) {
  if (is.null(x) || !length(x)) return(character())
  x   <- unique(tolower(as.character(x)))
  bad <- setdiff(x, names(.code_languages()))
  if (length(bad))
    stop("Unsupported code_languages: ", paste(bad, collapse = ", "),
         ". Supported: ", paste(names(.code_languages()), collapse = ", "),
         call. = FALSE)
  x
}

#' Files in the code directories written in the requested languages
#'
#' @param cfg A site config list.
#' @return A named character vector: file paths, named by language.
#' @keywords internal
.foreign_files <- function(cfg) {
  langs <- cfg$code_languages
  if (!length(langs)) return(character())
  tbl <- .code_languages()
  out <- character()
  for (p in cfg$r_scripts_dir) {
    for (lang in langs) {
      rx <- paste0("\\.(", paste(tbl[[lang]]$ext, collapse = "|"), ")$")
      f  <- if (dir.exists(p)) {
        list.files(p, pattern = rx, recursive = TRUE, full.names = TRUE)
      } else if (file.exists(p) && grepl(rx, p)) p else character()
      if (length(f)) out <- c(out, stats::setNames(f, rep(lang, length(f))))
    }
  }
  out[!duplicated(out)]
}

#' Open an in-memory DuckDB with `sitting_duck` loaded
#'
#' @return A connection, or `NULL` (with a message saying why) when `duckdb` is
#'   missing or the extension cannot be installed.
#' @keywords internal
.sitting_duck_connection <- function() {
  if (!requireNamespace("duckdb", quietly = TRUE) ||
      !requireNamespace("DBI", quietly = TRUE)) {
    message("code_languages needs the 'duckdb' package -- skipping non-R code.")
    return(NULL)
  }
  tryCatch({
    con <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE))
    tryCatch(
      DBI::dbExecute(con, "LOAD sitting_duck;"),
      error = function(e)
        DBI::dbExecute(con, "INSTALL sitting_duck FROM community; LOAD sitting_duck;"))
    con
  }, error = function(e) {
    message("sitting_duck unavailable (", conditionMessage(e),
            ") -- skipping non-R code.")
    NULL
  })
}

#' Function definitions in non-R source files
#'
#' @param cfg A site config list; `cfg$code_languages` says which languages.
#' @param taken Names already used by R functions, so a clash gets a file prefix.
#' @return A list of definitions, each with `id`, `name`, `language`, `file`,
#'   `start`, `end`, `doc` and `text`. Empty when none were found or the
#'   extension is unavailable.
#' @keywords internal
.foreign_functions <- function(cfg, taken = character()) {
  files <- .foreign_files(cfg)
  if (!length(files)) return(list())
  con <- .sitting_duck_connection()
  if (is.null(con)) return(list())
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)

  defs <- list()
  for (i in seq_along(files)) {
    f    <- files[[i]]
    lang <- names(files)[i]
    nodes <- tryCatch(
      DBI::dbGetQuery(con, sprintf(
        "SELECT name, semantic_type AS kind, start_line AS start, end_line AS stop
         FROM read_ast(%s)
         WHERE name <> '' AND name <> type AND semantic_type IN (240, 241, 248)",
        DBI::dbQuoteString(con, f))),
      error = function(e) {
        message("  [skip] ", basename(f), ": ", conditionMessage(e))
        NULL
      })
    if (is.null(nodes) || !nrow(nodes)) next
    nodes <- nodes[!duplicated(nodes[c("name", "start", "kind")]), , drop = FALSE]
    lines <- .read_lines_utf8(f)
    fns   <- nodes[nodes$kind != 248, , drop = FALSE]
    cls   <- nodes[nodes$kind == 248, , drop = FALSE]

    for (j in seq_len(nrow(fns))) {
      fn <- fns[j, ]
      # A function inside another function is an implementation detail.
      inside_fn <- fns$start <= fn$start & fns$stop >= fn$stop &
        !(seq_len(nrow(fns)) == j)
      if (any(inside_fn)) next
      # A method is named for its innermost enclosing class.
      enc <- cls[cls$start <= fn$start & cls$stop >= fn$stop, , drop = FALSE]
      nm  <- if (nrow(enc)) paste0(enc$name[which.max(enc$start)], ".", fn$name) else fn$name
      defs[[length(defs) + 1L]] <- list(
        name = nm, language = lang, file = f,
        start = fn$start, end = fn$stop,
        doc  = .foreign_doc(lines, fn$start, fn$stop, lang),
        text = paste(lines[seq.int(fn$start, min(fn$stop, length(lines)))], collapse = "\n"))
    }
  }

  # One page per name. A name already used -- by an R function, or by the same
  # name in another file -- is prefixed with its file: `clean` in `etl.py`
  # becomes `etl.clean`.
  used <- taken
  for (k in seq_along(defs)) {
    id <- defs[[k]]$name
    if (id %in% used)
      id <- paste0(tools::file_path_sans_ext(basename(defs[[k]]$file)), ".", id)
    used <- c(used, id)
    defs[[k]]$id <- id
  }
  defs
}

#' The comment or docstring that documents a function
#'
#' The comment block directly above the definition, or -- for Python -- the
#' docstring that opens its body.
#'
#' @param lines The file's lines.
#' @param start,end The definition's first and last line.
#' @param lang A language from `.code_languages()`.
#' @return The text with comment markers removed, or `""`.
#' @keywords internal
.foreign_doc <- function(lines, start, end, lang) {
  if (identical(lang, "python")) {
    # Skip to the end of the signature (a line ending in ':'), then look for a
    # triple-quoted string as the first statement.
    i <- start
    while (i < min(end, length(lines)) && !grepl(":\\s*(#.*)?$", lines[i])) i <- i + 1L
    j <- i + 1L
    while (j <= min(end, length(lines)) && !nzchar(trimws(lines[j]))) j <- j + 1L
    if (j <= min(end, length(lines))) {
      open <- regmatches(lines[j], regexpr("^\\s*[rRuUbBfF]{0,2}(\"\"\"|''')", lines[j]))
      if (length(open)) {
        q    <- if (grepl("\"\"\"", open)) "\"\"\"" else "'''"
        body <- sub("^\\s*[rRuUbBfF]{0,2}(\"\"\"|''')", "", lines[j])
        got  <- character()
        k    <- j
        repeat {
          if (grepl(q, body, fixed = TRUE)) {
            got <- c(got, sub(paste0("\\s*", q, ".*$"), "", body))
            break
          }
          got <- c(got, body)
          k <- k + 1L
          if (k > min(end, length(lines))) break
          body <- lines[k]
        }
        return(trimws(paste(trimws(got), collapse = "\n")))
      }
    }
  }
  style <- .code_languages()[[lang]]$style
  marker <- switch(style,
    hash  = "^\\s*#+\\s?",
    dash  = "^\\s*--+\\s?",
    slash = "^\\s*(///?|//!|/\\*\\*?|\\*/|\\*)\\s?")
  out <- character()
  i   <- start - 1L
  while (i >= 1L && grepl(marker, lines[i])) {
    out <- c(sub("\\s*\\*/\\s*$", "", sub(marker, "", lines[i])), out)
    i   <- i - 1L
  }
  # A shebang or an encoding line is not documentation.
  out <- out[!grepl("^!|^-\\*-|^coding[:=]", out)]
  trimws(paste(out, collapse = "\n"))
}

#' Write function pages for non-R code
#'
#' Called by [generate_all_function_pages()] when `cfg$code_languages` is set.
#' Also records what each page says in `functions_foreign.json`, so the search
#' index, the analytics tables and `llms.txt` can describe these functions
#' without parsing the files a second time.
#'
#' @param cfg A site config list.
#' @param taken Names already used by R functions.
#' @return The page names written, invisibly.
#' @keywords internal
.generate_foreign_function_pages <- function(cfg, taken = character()) {
  index_path <- file.path(cfg$site_path, "functions_foreign.json")
  if (file.exists(index_path)) file.remove(index_path)
  defs <- .foreign_functions(cfg, taken)
  if (!length(defs)) return(invisible(character()))

  summary <- list()
  for (d in defs) {
    message("  Function (", d$language, "): ", d$id)
    repo_href <- .function_repo_link(d$id, d$file, cfg, line = d$start)
    where <- if (!is.null(repo_href)) {
      paste0("[`", basename(d$file), "`](", repo_href, ")")
    } else paste0("`", basename(d$file), "`")
    docs <- if (nzchar(d$doc)) d$doc else .no_doc_comment_msg()
    block <- paste0(
      "## Documentation\n\n", docs, "\n\n",
      "## Source\n\n",
      "Defined in ", where, " (", d$language, ", lines ", d$start, "-", d$end, ")\n\n",
      "```", d$language, "\n", d$text, "\n```\n")
    .write_generated_md(
      path            = file.path(cfg$functions_dir, paste0(d$id, ".md")),
      title_line      = paste0("# Function: `", d$id, "`"),
      description     = NA_character_,
      generated_block = block)
    first <- strsplit(d$doc, "\n\n", fixed = TRUE)[[1]][1]
    summary[[d$id]] <- list(
      description = if (is.na(first)) "" else gsub("\\s+", " ", first),
      source_file = basename(d$file))
  }
  .write_lines_utf8(jsonlite::toJSON(summary, auto_unbox = TRUE, pretty = TRUE), index_path)
  invisible(names(summary))
}

# What a page for a function with no comment says; the viewer's documentation
# coverage counts it like the roxygen placeholder.
.no_doc_comment_msg <- function() "_No documentation comment found._"

#' Descriptions of the non-R functions, as recorded by the last run
#'
#' @param cfg A site config list.
#' @return A named list of `description` and `source_file`; empty when there are
#'   none.
#' @keywords internal
.foreign_index <- function(cfg) {
  p <- file.path(cfg$site_path, "functions_foreign.json")
  if (!file.exists(p)) return(list())
  tryCatch(jsonlite::fromJSON(p, simplifyVector = FALSE), error = function(e) list())
}

#' What the outputs say about a function: its description and source file
#'
#' One place for the lookup the search index, the analytics tables and the
#' database each used to do on their own, now that a function may be R (read
#' from roxygen) or another language (read from the last run's index).
#'
#' @param fn Function name.
#' @param cfg A site config list.
#' @param r_files R files, from `.function_r_files()`.
#' @return A list with `description` and `source_file` (both `""` when unknown).
#' @keywords internal
.function_summary <- function(fn, cfg, r_files = .function_r_files(cfg)) {
  src <- .find_function_file(fn, r_files)
  if (!is.null(src)) {
    docs <- suppressWarnings(get_fn_docs(fn, src, run_code = isTRUE(cfg$run_r_code)))
    return(list(description = if (!is.null(docs)) .docs_description(docs) else "",
                source_file = basename(src)))
  }
  f <- .foreign_index(cfg)[[fn]]
  list(description = f$description %||% "", source_file = f$source_file %||% "")
}
