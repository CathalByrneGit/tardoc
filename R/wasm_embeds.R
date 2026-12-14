# R/wasm_embeds.R
#
# What the static WASM page carries beyond the three tables: the markdown of the
# notes and pages, and the source of any non-R code. With them the browser can
# run the `markdown` and `sitting_duck` DuckDB extensions itself -- they have
# browser builds on the DuckDB 2.0 engine -- to search the notes and to explore
# the code, with no server and nothing installed.
#
# Both are bounded: a page that grows without limit is a page nobody opens.

#' Markdown the static analytics page can search
#'
#' The user's own notes come first, then function pages (their documentation),
#' then target pages. Unwritten note stubs (only HTML comments) are left out, as
#' are the dependency-graph fences, which are diagram, not text. Whole files are
#' kept or dropped -- never cut mid-way -- and what does not fit in `cap` bytes
#' is left out with a message.
#'
#' @param cfg A site config list.
#' @param cap Maximum total size of the embedded text, in bytes.
#' @return A list of `list(path, text)`, `path` relative to the site folder.
#' @keywords internal
.embedded_docs <- function(cfg, cap = 1.5e6) {
  collect <- function(dir) {
    if (!dir.exists(dir)) return(character())
    sort(list.files(dir, pattern = "\\.md$", recursive = TRUE, full.names = TRUE))
  }
  site  <- normalizePath(cfg$site_path, winslash = "/", mustWork = FALSE)
  files <- c(collect(cfg$notes_dir), collect(cfg$functions_dir), collect(cfg$targets_dir))
  out   <- list()
  used  <- 0
  left  <- 0L
  for (f in files) {
    txt <- .read_text_utf8(f)
    txt <- gsub("(?s)<!--.*?-->", "", txt, perl = TRUE)
    txt <- gsub("(?s)```\\s*mermaid.*?```", "", txt, perl = TRUE)
    txt <- trimws(gsub("\n{3,}", "\n\n", txt))
    if (!nzchar(txt)) next
    size <- nchar(txt, type = "bytes")
    if (used + size > cap) { left <- left + 1L; next }
    used <- used + size
    rel  <- substring(normalizePath(f, winslash = "/", mustWork = FALSE), nchar(site) + 2L)
    out[[length(out) + 1L]] <- list(path = rel, text = txt)
  }
  if (left > 0L)
    message("  WASM page: ", left, " markdown file(s) left out to keep it under ",
            round(cap / 1e6, 1), " MB.")
  out
}

#' Non-R source the static analytics page can parse in the browser
#'
#' Only when `code_languages` is set, and only the files that setting covers.
#'
#' @param cfg A site config list.
#' @param cap Maximum total size, in bytes.
#' @return A list of `list(path, language, text)`, `path` relative to the project.
#' @keywords internal
.embedded_code <- function(cfg, cap = 5e5) {
  files <- .foreign_files(cfg)
  if (!length(files)) return(list())
  proj <- normalizePath(cfg$project_path, winslash = "/", mustWork = FALSE)
  out  <- list()
  used <- 0
  for (i in seq_along(files)) {
    f   <- files[[i]]
    txt <- .read_text_utf8(f)
    if (used + nchar(txt, type = "bytes") > cap) next
    used <- used + nchar(txt, type = "bytes")
    rel  <- substring(normalizePath(f, winslash = "/", mustWork = FALSE), nchar(proj) + 2L)
    out[[length(out) + 1L]] <- list(path = rel, language = names(files)[i], text = txt)
  }
  out
}
