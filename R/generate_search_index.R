# R/generate_search_index.R

#' Generate a search index for the viewer
#'
#' Writes `search_index.json` into `cfg$site_path`. The viewer uses this for
#' instant full-text search across all targets and functions without any
#' server-side infrastructure.
#'
#' @param targets_data   Output of [load_targets_data()].
#' @param function_names Character vector of function names from
#'   [generate_all_function_pages()].
#' @param cfg            A site config list.
#'
#' @return Path to `search_index.json` invisibly.
#' @export
generate_search_index <- function(targets_data, function_names, cfg) {
  target_entries <- lapply(targets_data$target_names, function(target_name) {
    manifest_row <- dplyr::filter(targets_data$manifest, .data$name == target_name)
    dep          <- get_target_network_dependencies(
      target_name, targets_data$network, max_depth_up = 1, max_depth_down = 1
    )

    description <- .pull_description(manifest_row)
    command     <- dplyr::pull(manifest_row, "command")
    status      <- .target_status(target_name, targets_data$meta,
                                 targets_data$outdated,
                                 isTRUE(targets_data$has_store))

    list(
      type        = "target",
      name        = target_name,
      description = if (is.na(description)) "" else description,
      command     = command,
      upstream    = as.list(dep$upstream),
      downstream  = as.list(dep$downstream),
      status      = status,
      # The badge shows the label; the class is keyed off `status`.
      status_label = .status_label(status),
      # Where the target's published report is, relative to the docs folder.
      output      = targets_data$reports[[target_name]]$href %||% "",
      file        = paste0("targets/", target_name, ".md")
    )
  })

  function_entries <- lapply(function_names, function(fn_name) {
    # Find which R file defines this function
    # The roxygen description keeps the search index's own (first-sentence)
    # shape; a function in another language carries its comment's first block.
    src_file   <- .find_function_file(fn_name, .function_r_files(cfg))
    docs       <- if (!is.null(src_file)) {
      suppressWarnings(get_fn_docs(fn_name, src_file, run_code = isTRUE(cfg$run_r_code)))
    } else NULL
    s          <- .function_summary(fn_name, cfg)
    short_desc <- if (!is.null(docs)) .extract_description(docs) else s$description

    list(
      type        = "function",
      name        = fn_name,
      description = short_desc,
      source_file = s$source_file,
      file        = paste0("functions/", fn_name, ".md")
    )
  })

  index <- list(
    generated = as.character(Sys.time()),
    targets   = target_entries,
    functions = function_entries
  )

  out_path <- file.path(cfg$site_path, "search_index.json")
  .write_lines_utf8(jsonlite::toJSON(index, auto_unbox = TRUE, pretty = TRUE),
             out_path)
  message("Search index written: ", out_path)
  invisible(out_path)
}

# ---- private ----------------------------------------------------------------

.find_function_file <- function(func_name, r_files) {
  for (f in r_files) {
    if (func_name %in% .file_defines(f)) return(f)
  }
  NULL
}
