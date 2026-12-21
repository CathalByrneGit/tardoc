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
  # A series is a numeric vector, but its span matters more than its values.
  if (inherits(x, "ts")) {
    ts <- .tailored_summary(x)
    if (!is.null(ts)) return(list(kind = "other", class = cl, facts = ts$facts))
  }
  if (is.atomic(x) && !is.null(x)) {
    n <- min(length(x), rows * 2L)
    return(list(kind = "vector", class = cl, type = typeof(x), length = length(x),
                levels = if (is.factor(x)) nlevels(x) else NULL,
                facts = .vector_facts(x),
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
  tailored <- .tailored_summary(x)
  list(kind = "other", class = cl, facts = tailored$facts,
       coefficients = tailored$coefficients,
       structure = if (is.null(tailored)) .structure_lines(x, width = width * 2L))
}

.fact <- function(label, value) list(label = label, value = as.character(value)[1])
.num  <- function(v, digits = 4L) {
  if (is.null(v) || !length(v) || is.na(v[1])) return("NA")
  trimws(formatC(v[1], digits = digits, format = "g"))
}

#' A few numbers that describe a vector
#'
#' Range and centre for numbers, the span for dates and times, the number of
#' distinct values for text and factors, and how many are `TRUE` for logicals.
#' `NULL` when there is nothing to add.
#'
#' @param x An atomic vector.
#' @return A list of `label`/`value` pairs, or `NULL`.
#' @keywords internal
.vector_facts <- function(x) {
  tryCatch({
    na <- sum(is.na(x))
    out <- if (inherits(x, c("Date", "POSIXct"))) {
      r <- range(x, na.rm = TRUE)
      list(.fact("from", format(r[1])), .fact("to", format(r[2])))
    } else if (is.factor(x) || is.character(x)) {
      list(.fact("distinct", length(unique(x))))
    } else if (is.logical(x)) {
      list(.fact("TRUE", sum(x, na.rm = TRUE)), .fact("FALSE", sum(!x, na.rm = TRUE)))
    } else if (is.numeric(x)) {
      list(.fact("min", .num(min(x, na.rm = TRUE))), .fact("median", .num(stats::median(x, na.rm = TRUE))),
           .fact("mean", .num(mean(x, na.rm = TRUE))), .fact("max", .num(max(x, na.rm = TRUE))))
    } else NULL
    if (na > 0L) out <- c(out, list(.fact("missing", na)))
    out
  }, error = function(e) NULL, warning = function(w) NULL)
}

#' A readable summary of a model, test, plot or time series
#'
#' For the object types people most often keep in a pipeline: the numbers that
#' `print()` would show, worked out directly. Nothing is printed or drawn, so a
#' plot is described by its layers and labels rather than rendered. Anything
#' else, or any failure, returns `NULL` and the caller falls back to `str()`.
#'
#' @param x Any R object.
#' @return `NULL`, or a list with `facts` (label/value pairs) and optionally
#'   `coefficients` (a `columns`/`head` table).
#' @keywords internal
.tailored_summary <- function(x) {
  tryCatch({
    if (inherits(x, "glm"))        .summary_glm(x)
    else if (inherits(x, "lm"))    .summary_lm(x)
    else if (inherits(x, "htest")) .summary_htest(x)
    else if (inherits(x, "ggplot")) .summary_ggplot(x)
    else if (inherits(x, "ts"))    .summary_ts(x)
    else NULL
  }, error = function(e) NULL, warning = function(w) NULL)
}

.coef_table <- function(m, max_rows = 10L) {
  m <- m[seq_len(min(nrow(m), max_rows)), , drop = FALSE]
  cols <- colnames(m)
  list(columns = c(list(list(name = "term", type = "")),
                   lapply(cols, function(n) list(name = n, type = ""))),
       head = lapply(seq_len(nrow(m)), function(i)
         c(rownames(m)[i], vapply(seq_along(cols), function(j) .num(m[i, j]), ""))))
}

.summary_lm <- function(x) {
  s <- summary(x)
  f <- list(.fact("formula", paste(deparse(stats::formula(x), width.cutoff = 200L), collapse = " ")),
            .fact("observations", length(stats::residuals(x))),
            .fact("R\u00b2", .num(s$r.squared)),
            .fact("adjusted R\u00b2", .num(s$adj.r.squared)),
            .fact("residual std. error", .num(s$sigma)))
  list(facts = f, coefficients = .coef_table(s$coefficients))
}

.summary_glm <- function(x) {
  s <- summary(x)
  f <- list(.fact("formula", paste(deparse(stats::formula(x), width.cutoff = 200L), collapse = " ")),
            .fact("family", paste0(x$family$family, " (", x$family$link, " link)")),
            .fact("observations", length(stats::residuals(x))),
            .fact("null deviance", .num(x$null.deviance)),
            .fact("residual deviance", .num(x$deviance)),
            .fact("AIC", .num(x$aic)))
  list(facts = f, coefficients = .coef_table(s$coefficients))
}

.summary_htest <- function(x) {
  f <- list(.fact("test", x$method))
  if (!is.null(x$statistic))
    f <- c(f, list(.fact(names(x$statistic)[1], .num(x$statistic))))
  if (!is.null(x$parameter))
    f <- c(f, list(.fact(names(x$parameter)[1], .num(x$parameter))))
  f <- c(f, list(.fact("p-value", .num(x$p.value))))
  if (!is.null(x$alternative)) f <- c(f, list(.fact("alternative", x$alternative)))
  if (!is.null(x$data.name))   f <- c(f, list(.fact("data", x$data.name)))
  if (!is.null(x$conf.int))
    f <- c(f, list(.fact("confidence interval",
                         paste(.num(x$conf.int[1]), "to", .num(x$conf.int[2])))))
  list(facts = f)
}

.summary_ggplot <- function(x) {
  geoms <- vapply(x$layers, function(l) sub("^Geom", "", class(l$geom)[1]), "")
  lab <- function(k) { v <- x$labels[[k]]; if (is.null(v) || !is.character(v)) NULL else v[1] }
  f <- list(.fact("layers", if (length(geoms)) paste(geoms, collapse = ", ") else "none"))
  for (k in c("title", "x", "y", "colour", "fill")) {
    if (!is.null(lab(k))) f <- c(f, list(.fact(k, lab(k))))
  }
  if (!is.null(x$facet) && !inherits(x$facet, "FacetNull"))
    f <- c(f, list(.fact("facets", sub("^Facet", "", class(x$facet)[1]))))
  list(facts = f)
}

.summary_ts <- function(x) {
  tp <- stats::tsp(x)
  list(facts = list(.fact("start", paste(stats::start(x), collapse = "-")),
                    .fact("end", paste(stats::end(x), collapse = "-")),
                    .fact("frequency", tp[3]),
                    .fact("observations", length(x))))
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
