# R/target_preview.R
#
# An opt-in look at what a target holds.
#
# Everything else tardoc shows about a target comes from the store's metadata
# (tar_meta(), tar_progress()), which never opens an object. A preview does:
# it reads the stored value with targets::tar_read_raw(), so it is off unless
# asked for (`previews = TRUE`), refuses anything over a size limit, and puts
# only a summary into the page: the class, the dimensions, the column names
# and types, and the first few rows, with each cell cut short. The values
# become part of the published site, which is why a person chooses it.

#' Summarise one stored value for display
#'
#' A pure function of the value, so it is tested without a store. Data frames and
#' matrices give their dimensions, columns and first rows; atomic vectors their
#' type, length and first values; lists their length and element names;
#' anything else its class.
#'
#' @param x Any R object.
#' @param rows Integer. Rows (or elements) to show.
#' @param cols Integer. Columns to show.
#' @param width Integer. Characters kept from each cell.
#' @return A list with `kind` (`"table"`, `"vector"`, `"list"` or `"other"`),
#'   `class`, and the fields that kind needs.
#' @keywords internal
.summarise_value <- function(x, rows = 5L, cols = 12L, width = 40L) {
  cell <- function(v) {
    out <- tryCatch({
      if (is.list(v)) "<list>"
      else if (length(v) != 1L) "?"
      else if (is.na(v)) "NA"
      else paste(format(v, trim = TRUE), collapse = " ")
    }, error = function(e) "?")
    out <- enc2utf8(out)
    if (nchar(out, allowNA = TRUE) > width) paste0(substr(out, 1L, width - 1L), "\u2026") else out
  }
  cl <- as.character(class(x))

  if (is.data.frame(x) || is.matrix(x)) {
    df   <- if (is.matrix(x)) as.data.frame(x, stringsAsFactors = FALSE) else x
    show <- seq_len(min(ncol(df), cols))
    n    <- min(nrow(df), rows)
    cols_info <- lapply(show, function(j) {
      list(name = enc2utf8(names(df)[j]),
           type = as.character(class(df[[j]]))[1])
    })
    body <- lapply(seq_len(n), function(i) {
      vapply(show, function(j) cell(df[[j]][i]), character(1))
    })
    return(list(kind = "table", class = cl, rows = nrow(df), cols = ncol(df),
                columns = cols_info, head = body,
                more_cols = max(0L, ncol(df) - length(show))))
  }
  if (is.atomic(x) && !is.null(x)) {
    n <- min(length(x), rows * 2L)
    return(list(kind = "vector", class = cl, type = typeof(x), length = length(x),
                levels = if (is.factor(x)) nlevels(x) else NULL,
                head = vapply(seq_len(n), function(i) cell(x[i]), character(1))))
  }
  # A list with a class of its own -- a model, a plot, a fitted workflow -- says
  # more through str() than through its element names.
  if (is.list(x) && identical(cl, "list")) {
    nm <- names(x)
    k  <- min(length(x), 10L)
    items <- lapply(seq_len(k), function(i) {
      list(name = if (is.null(nm) || !nzchar(nm[i])) paste0("[[", i, "]]") else enc2utf8(nm[i]),
           type = as.character(class(x[[i]]))[1])
    })
    return(list(kind = "list", class = cl, length = length(x), items = items))
  }
  list(kind = "other", class = cl, structure = .structure_lines(x, width = width * 2L))
}

#' The first lines of `str()` for an object
#'
#' `str()` describes an object without printing or drawing it, so it is safe on
#' plots and widgets, where `print()` would render one. Depth, list length and
#' time are capped; any failure gives no lines rather than an error.
#'
#' @param x Any R object.
#' @param lines Integer. Lines to keep.
#' @param width Integer. Characters kept per line.
#' @return A character vector, possibly empty.
#' @keywords internal
.structure_lines <- function(x, lines = 14L, width = 80L) {
  out <- tryCatch({
    setTimeLimit(elapsed = 5, transient = TRUE)
    on.exit(setTimeLimit(elapsed = Inf, transient = FALSE), add = TRUE)
    utils::capture.output(utils::str(x, max.level = 2L, list.len = 8L,
                                     vec.len = 3L, give.attr = FALSE,
                                     give.head = TRUE, width = width))
  }, error = function(e) character())
  out <- enc2utf8(substr(out, 1L, width))
  utils::head(out, lines)
}

#' Why a target cannot be previewed, or `NULL` when it can
#'
#' @param name Target name.
#' @param meta The `meta` tibble from [load_targets_data()].
#' @param max_bytes Largest stored object that may be read.
#' @return `NULL`, or a one-line reason.
#' @keywords internal
.preview_skip_reason <- function(name, meta, max_bytes) {
  row <- meta[meta$name == name, , drop = FALSE]
  if (!nrow(row) || is.na(row$time[1])) return("not built")
  if (!is.na(row$error[1])) return("errored")
  has <- function(col) col %in% names(row) && !is.na(row[[col]][1])
  if (has("type") && row$type[1] == "pattern") return("branched")
  if (has("format") && row$format[1] %in% c("file", "file_fast", "url"))
    return("a file target")
  if (has("repository") && row$repository[1] != "local")
    return(paste0("stored in ", row$repository[1]))
  if (has("bytes") && row$bytes[1] > max_bytes) {
    return(sprintf("%s is over the %s limit",
                   .format_bytes(row$bytes[1]), .format_bytes(max_bytes)))
  }
  NULL
}

.format_bytes <- function(b) {
  if (b >= 1024^3) sprintf("%.1f GB", b / 1024^3)
  else if (b >= 1024^2) sprintf("%.1f MB", b / 1024^2)
  else if (b >= 1024) sprintf("%.0f kB", b / 1024)
  else sprintf("%d B", as.integer(b))
}

#' Previews for every target that can have one
#'
#' Read-only: it opens stored objects and changes nothing. Returns an empty list
#' unless `cfg$previews` is on. Targets that cannot be previewed carry a `note`
#' saying why, so the page does not look as though the feature failed.
#'
#' @param targets_data Output of [load_targets_data()].
#' @param cfg Site configuration from [build_site_config()].
#' @return A named list, one element per target.
#' @keywords internal
target_previews <- function(targets_data, cfg) {
  if (!isTRUE(cfg$previews) || !isTRUE(targets_data$has_store)) return(list())
  max_bytes <- (cfg$preview_max_mb %||% 10) * 1024^2
  names_    <- as.character(targets_data$target_names)

  out <- lapply(names_, function(nm) {
    why <- .preview_skip_reason(nm, targets_data$meta, max_bytes)
    if (!is.null(why)) {
      # Never-built targets have nothing to say, and a note on each would be
      # noise on a pipeline that has not been run.
      return(if (why %in% c("not built", "errored")) NULL
             else list(note = paste0("Not previewed: ", why, ".")))
    }
    tryCatch({
      value <- withr::with_dir(cfg$project_path,
        suppressWarnings(suppressMessages(
          targets::tar_read_raw(nm, store = cfg$targets_store))))
      .summarise_value(value)
    }, error = function(e) {
      list(note = paste0("Not previewed: could not be read (",
                         substr(conditionMessage(e), 1L, 80L), ")."))
    })
  })
  stats::setNames(out, names_)[!vapply(out, is.null, logical(1))]
}
