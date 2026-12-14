# R/generate_tardoc_db.R
#
# Generates tardoc/tardoc.duckdb -- the server-side DuckDB database.
# Capability layers (each gracefully optional):
#
#   1. Always:   targets, functions, edges tables
#   2. Always:   built-in FTS index
#   3. Optional: subtoken      -> embeddings (256-dim, model bundled, offline)
#   4. Optional: markdown      -> notes and pages as searchable sections
#   5. Optional: duckdb_mcp    -> install extension + write MCP config
#   8. Always:   _meta (wide flags) + _meta_detail (flags plus skip reason)

#' Generate the tardoc DuckDB analytics database
#'
#' Creates `tardoc/tardoc.duckdb`. Attempts each capability layer in turn;
#' skips cleanly if the required extension is unavailable. The `_meta` table
#' records which capabilities succeeded so the analytics viewer can adapt its
#' UI accordingly.
#'
#' @param targets_data   Output of [load_targets_data()].
#' @param function_names Character vector of function names.
#' @param cfg            A site config list.
#' @param db_extensions Logical. When `TRUE`, attempts to install community
#'   extensions: `subtoken` (embeddings for semantic search; the model ships
#'   inside the extension, so nothing else is downloaded), `markdown` (notes
#'   and pages as searchable sections) and `duckdb_mcp` (MCP server config). Each step is wrapped in `tryCatch`; a failure skips
#'   that layer and the reason is recorded in the `_meta_detail` table.
#'   Default `FALSE` -- core tables and FTS only.
#'
#' @return Path to `tardoc.duckdb` invisibly, or `NULL` if the `duckdb`
#'   package is not installed.
#' @export
generate_tardoc_db <- function(targets_data, function_names, cfg,
                               db_extensions = FALSE) {
  if (!requireNamespace("duckdb", quietly = TRUE)) {
    message("'duckdb' not installed -- skipping tardoc.duckdb. ",
            "Install with: install.packages('duckdb')")
    return(invisible(NULL))
  }

  db_path <- file.path(cfg$site_path, "tardoc.duckdb")
  if (file.exists(db_path)) file.remove(db_path)

  con <- duckdb::dbConnect(duckdb::duckdb(), db_path)
  on.exit(duckdb::dbDisconnect(con, shutdown = TRUE), add = TRUE)

  message("Building tardoc.duckdb...")

  # ---- 1. Core tables -------------------------------------------------------
  .create_core_tables(con, targets_data, function_names, cfg)

  # ---- 2. FTS (built-in) ---------------------------------------------------
  has_fts <- FALSE
  fts_error <- NA_character_
  tryCatch({
    tryCatch(
      DBI::dbExecute(con, "LOAD fts;"),  # bundled on most systems
      error = function(e) DBI::dbExecute(con, "INSTALL fts; LOAD fts;")  # download if needed
    )
    DBI::dbExecute(con, "PRAGMA create_fts_index('targets',   'name', 'name', 'description', 'command')")
    DBI::dbExecute(con, "PRAGMA create_fts_index('functions', 'name', 'name', 'description')")
    has_fts <- TRUE
    message("  FTS index built.")
  }, error = function(e) {
    fts_error <<- conditionMessage(e)
    message("  FTS unavailable: ", conditionMessage(e))
  })

  # ---- 3-7. Community extensions (opt-in) ---------------------------------
  if (!isTRUE(db_extensions)) {
    message("  Skipping community extensions (db_extensions = FALSE).")
    message("  Re-run with db_extensions = TRUE to add semantic search")
    message("  and MCP support.")
  }

  # ---- 3. Embeddings (subtoken) --------------------------------------------
  # subtoken ships its model inside the extension (static 256-dim embeddings),
  # so nothing is downloaded at build time or query time. It replaces
  # quackformers, which fetched a BERT model on first use and whose community
  # build lagged the DuckDB release.
  has_embeddings <- FALSE
  emb_error <- if (!isTRUE(db_extensions)) "db_extensions = FALSE" else NA_character_
  if (isTRUE(db_extensions)) tryCatch({
    message("  Installing subtoken (embeddings)...")
    DBI::dbExecute(con, "INSTALL subtoken FROM community; LOAD subtoken;")
    DBI::dbExecute(con, "ALTER TABLE targets   ADD COLUMN embedding FLOAT[]")
    DBI::dbExecute(con, "ALTER TABLE functions ADD COLUMN embedding FLOAT[]")
    DBI::dbExecute(con, "UPDATE targets   SET embedding = subtoken_embed(name || ' ' || COALESCE(description,'') || ' ' || command)")
    DBI::dbExecute(con, "UPDATE functions SET embedding = subtoken_embed(name || ' ' || COALESCE(description,''))")
    has_embeddings <- TRUE
    message("  Embeddings generated.")
  }, error = function(e) {
    emb_error <<- conditionMessage(e)
    message("  subtoken unavailable: ", conditionMessage(e))
  })

  # ---- 4. Markdown sections --------------------------------------------------
  # The notes and pages as one row per section, so what people wrote about the
  # pipeline is searchable alongside the targets and functions themselves.
  has_markdown <- FALSE
  md_error <- if (!isTRUE(db_extensions)) "db_extensions = FALSE" else NA_character_
  if (isTRUE(db_extensions)) tryCatch({
    message("  Installing markdown (document sections)...")
    DBI::dbExecute(con, "INSTALL markdown FROM community; LOAD markdown;")
    .create_doc_sections(con, cfg)
    if (has_fts)
      DBI::dbExecute(con, "PRAGMA create_fts_index('doc_sections', 'id', 'title', 'text')")
    if (has_embeddings) {
      DBI::dbExecute(con, "ALTER TABLE doc_sections ADD COLUMN embedding FLOAT[]")
      DBI::dbExecute(con, "UPDATE doc_sections SET embedding = subtoken_embed(title || ' ' || substr(text, 1, 2000))")
    }
    has_markdown <- TRUE
    message("  Document sections indexed.")
  }, error = function(e) {
    md_error <<- conditionMessage(e)
    message("  markdown unavailable: ", conditionMessage(e))
  })

  # ---- 5. duckdb_mcp: install + write config --------------------------------
  has_mcp <- FALSE
  mcp_error <- if (!isTRUE(db_extensions)) "db_extensions = FALSE" else NA_character_
  if (isTRUE(db_extensions)) tryCatch({
    message("  Installing duckdb_mcp...")
    DBI::dbExecute(con, "INSTALL duckdb_mcp FROM community; LOAD duckdb_mcp;")
    .write_mcp_config(cfg, db_path)
    has_mcp <- TRUE
    message("  MCP config written: ", file.path(cfg$site_path, "tardoc_mcp_config.json"))
  }, error = function(e) {
    mcp_error <<- conditionMessage(e)
    message("  duckdb_mcp unavailable: ", conditionMessage(e))
  })

  # ---- 6. Capability metadata ----------------------------------------------
  # One row per capability, with the reason it is off. Recording the reason
  # means a FALSE flag is diagnosable instead of just mysterious.
  meta <- data.frame(
    capability = c("fts", "embeddings", "markdown", "mcp"),
    available  = c(has_fts, has_embeddings, has_markdown, has_mcp),
    reason     = c(fts_error, emb_error, md_error, mcp_error),
    stringsAsFactors = FALSE
  )
  DBI::dbWriteTable(con, "_meta_detail", meta, overwrite = TRUE)

  # Wide single-row _meta is the shape view_tardoc_db() and the README
  # document, so it stays exactly as it was; _meta_detail carries the reasons.
  DBI::dbExecute(con, sprintf(
    "CREATE TABLE _meta AS SELECT %s AS has_fts, %s AS has_embeddings,
     %s AS has_markdown, %s AS has_mcp",
    tolower(has_fts), tolower(has_embeddings), tolower(has_markdown),
    tolower(has_mcp)
  ))

  message("tardoc.duckdb ready: ", db_path)
  message(sprintf(
    "  FTS=%s  Embeddings=%s  Markdown=%s  MCP=%s",
    has_fts, has_embeddings, has_markdown, has_mcp
  ))

  invisible(db_path)
}

# ---- private ----------------------------------------------------------------

.create_core_tables <- function(con, targets_data, function_names, cfg) {
  target_rows <- lapply(targets_data$target_names, function(tn) {
    dep <- get_target_network_dependencies(
      tn, targets_data$network, max_depth_up = Inf, max_depth_down = Inf
    )
    b <- .target_basics(tn, targets_data)
    data.frame(
      name         = tn,
      description  = b$description,
      command      = b$command,
      status       = b$status,
      last_built   = b$last_built,
      n_upstream   = length(dep$upstream),
      n_downstream = length(dep$downstream),
      notes        = read_note(tn, "targets", cfg),
      stringsAsFactors = FALSE
    )
  })
  # do.call(rbind, list()) is NULL, which dbWriteTable cannot write. A pipeline
  # with no targets, or with no documented functions, must still produce the
  # tables the viewer queries -- empty, not absent.
  DBI::dbWriteTable(con, "targets",
                    .rows_or_empty(target_rows, .targets_proto), overwrite = TRUE)

  r_files <- .function_r_files(cfg)
  func_rows <- lapply(function_names, function(fn) {
    s <- .function_summary(fn, cfg, r_files)
    data.frame(name = fn, description = s$description,
               source_file = s$source_file,
               notes = read_note(fn, "functions", cfg),
               stringsAsFactors = FALSE)
  })
  DBI::dbWriteTable(con, "functions",
                    .rows_or_empty(func_rows, .functions_proto), overwrite = TRUE)

  edges_df       <- as.data.frame(targets_data$network$edges)
  names(edges_df) <- c("from_target", "to_target")
  DBI::dbWriteTable(con, "edges", edges_df, overwrite = TRUE)
  message("  Core tables written.")
}

.write_mcp_config <- function(cfg, db_path) {
  # Generate a Claude Desktop config snippet.
  # The duckdb_mcp extension exposes the database via the MCP stdio protocol
  # when invoked as: duckdb <db> -c "LOAD duckdb_mcp; CALL mcp_serve();"
  config <- list(
    mcpServers = list(
      tardoc = list(
        command  = "duckdb",
        args     = list(
          normalizePath(db_path),
          "-unsigned",
          "-c",
          "INSTALL duckdb_mcp FROM community; LOAD duckdb_mcp; CALL mcp_serve();"
        ),
        env = list()
      )
    )
  )
  out <- file.path(cfg$site_path, "tardoc_mcp_config.json")
  .write_lines_utf8(jsonlite::toJSON(config, pretty = TRUE, auto_unbox = TRUE), out)
  invisible(out)
}


# One row per markdown section of the notes and the generated pages.
#
# `id` is unique (page + section) because the full-text index needs a key.
# Dependency-graph (mermaid) fences and HTML comments are removed before the text
# is taken, and sections left with nothing in them are dropped: a diagram, or the
# "this file is yours" stub in an unwritten note, only matches on noise.
.create_doc_sections <- function(con, cfg) {
  dirs  <- c(cfg$notes_dir, cfg$functions_dir, cfg$targets_dir)
  files <- unlist(lapply(dirs[dir.exists(dirs)], list.files, pattern = "\\.md$",
                         recursive = TRUE, full.names = TRUE))
  files <- normalizePath(files, winslash = "/", mustWork = FALSE)
  site  <- normalizePath(cfg$site_path, winslash = "/", mustWork = FALSE)

  if (!length(files)) {
    DBI::dbExecute(con, "CREATE TABLE doc_sections (id VARCHAR, page VARCHAR,
      kind VARCHAR, section_path VARCHAR, title VARCHAR, level INTEGER, text VARCHAR)")
    return(invisible(0L))
  }
  list_sql <- paste0("[", paste(DBI::dbQuoteString(con, files), collapse = ", "), "]")
  DBI::dbExecute(con, sprintf("
    CREATE TABLE doc_sections AS
    SELECT page || '#' || section_id AS id, page,
           CASE WHEN page LIKE 'notes/%%' THEN 'note'
                WHEN page LIKE 'functions/%%' THEN 'function'
                ELSE 'target' END AS kind,
           section_path, title, level, text
    FROM (
      SELECT substr(replace(filename, '\\', '/'), %d) AS page,
             section_id, section_path, title, level,
             md_to_text(body) AS text, body AS content
      FROM (
        SELECT *, regexp_replace(
                    regexp_replace(content, '(?s)```\\s*mermaid.*?```', '', 'g'),
                    '(?s)<!--.*?-->', '', 'g') AS body
        FROM read_markdown_sections(%s, filename := true)
      )
    )
    WHERE regexp_matches(content, '\\S')",
    nchar(site) + 2L, list_sql))

  # A page with no heading at all -- an overview or a note written as plain
  # prose -- has no sections, so it would vanish from the index. Take it whole.
  have    <- DBI::dbGetQuery(con, "SELECT DISTINCT page FROM doc_sections")$page
  rel     <- substring(files, nchar(site) + 2L)
  missing <- files[!rel %in% have]
  if (length(missing)) {
    DBI::dbExecute(con, sprintf("
      INSERT INTO doc_sections
      SELECT page || '#', page,
             CASE WHEN page LIKE 'notes/%%' THEN 'note'
                  WHEN page LIKE 'functions/%%' THEN 'function'
                  ELSE 'target' END,
             '', regexp_replace(page, '^.*/|\\.md$', '', 'g'), 1, md_to_text(content)
      FROM (SELECT substr(replace(filename, '\\', '/'), %d) AS page,
                   regexp_replace(content, '(?s)<!--.*?-->', '', 'g') AS content
            FROM read_text(%s))
      WHERE regexp_matches(content, '\\S')",
      nchar(site) + 2L,
      paste0("[", paste(DBI::dbQuoteString(con, missing), collapse = ", "), "]")))
  }
  invisible(DBI::dbGetQuery(con, "SELECT count(*) n FROM doc_sections")$n)
}


# Empty-table schemas, so the viewer's queries resolve even when a pipeline has
# no targets or no documented functions.
.targets_proto <- data.frame(
  name = character(), description = character(), command = character(),
  status = character(), last_built = character(),
  n_upstream = integer(), n_downstream = integer(), notes = character(),
  stringsAsFactors = FALSE
)

.functions_proto <- data.frame(
  name = character(), description = character(),
  source_file = character(), notes = character(),
  stringsAsFactors = FALSE
)

#' Bind row data frames, falling back to an empty typed schema
#'
#' @param rows  A list of one-row data frames, possibly empty.
#' @param proto A zero-row data frame giving the column names and types.
#' @return A data frame; `proto` when `rows` is empty.
#' @keywords internal
.rows_or_empty <- function(rows, proto) {
  if (length(rows) == 0) proto else do.call(rbind, rows)
}
