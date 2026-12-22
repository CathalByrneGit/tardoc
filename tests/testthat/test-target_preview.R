# Previews read stored values, so they are opt-in. These tests pin what is
# summarised, what is refused, and that nothing is opened unless asked for.

test_that("a data frame is summarised by shape, columns and first rows", {
  df <- data.frame(id = 1:10, name = letters[1:10], stringsAsFactors = FALSE)
  s <- .summarise_value(df, rows = 3)
  expect_equal(s$kind, "table")
  expect_equal(c(s$rows, s$cols), c(10L, 2L))
  expect_equal(vapply(s$columns, `[[`, "", "name"), c("id", "name"))
  expect_equal(vapply(s$columns, `[[`, "", "type"), c("integer", "character"))
  expect_length(s$head, 3L)
  expect_equal(s$head[[1]], c("1", "a"))
})

test_that("a wide table is cut to the column limit and says so", {
  wide <- as.data.frame(matrix(1:40, nrow = 2, ncol = 20))
  s <- .summarise_value(wide, cols = 5)
  expect_length(s$columns, 5L)
  expect_equal(s$more_cols, 15L)
})

test_that("cells are cut short, and NA and list cells are readable", {
  df <- data.frame(txt = strrep("x", 200), n = NA_real_)
  df$lst <- list(1:3)
  s <- .summarise_value(df, width = 10)
  expect_equal(nchar(s$head[[1]][1]), 10L)
  expect_match(s$head[[1]][1], "\u2026", fixed = TRUE)
  expect_equal(s$head[[1]][2], "NA")
  expect_equal(s$head[[1]][3], "<list>")
})

test_that("matrices, vectors, lists and other objects each get a summary", {
  expect_equal(.summarise_value(matrix(1:6, 2))$kind, "table")

  v <- .summarise_value(seq(0.5, 100, by = 0.5))
  expect_equal(v$kind, "vector")
  expect_equal(v$length, 200L)
  expect_equal(v$type, "double")
  expect_length(v$head, 10L)

  l <- .summarise_value(list(a = 1, b = "x", 3))
  expect_equal(l$kind, "list")
  expect_equal(vapply(l$items, `[[`, "", "name"), c("a", "b", "[[3]]"))

  o <- .summarise_value(function(x) x)
  expect_equal(o$kind, "other")
  expect_equal(o$class, "function")
  expect_equal(.summarise_value(NULL)$kind, "other")
})

test_that("a preview never contains more than the limits allow", {
  big <- data.frame(a = seq_len(1e5), b = "y")
  s <- .summarise_value(big)
  expect_lte(length(s$head), 5L)
  expect_equal(s$rows, 1e5)
})

test_that("only built, plain, small, local targets are previewed", {
  meta <- dplyr::tibble(
    name = c("ok", "never", "bad", "files", "huge", "branches", "remote"),
    type = c("stem", "stem", "stem", "stem", "stem", "pattern", "stem"),
    time = c("t", NA, "t", "t", "t", "t", "t"),
    error = c(NA, NA, "boom", NA, NA, NA, NA),
    format = c("rds", "rds", "rds", "file", "rds", "rds", "rds"),
    repository = c("local", "local", "local", "local", "local", "local", "aws"),
    bytes = c(100, NA, 100, 100, 5e8, 100, 100)
  )
  why <- function(n) .preview_skip_reason(n, meta, 1e7)
  expect_null(why("ok"))
  expect_equal(why("never"), "not built")
  expect_equal(why("bad"), "errored")
  expect_equal(why("files"), "a file target")
  expect_match(why("huge"), "over the")
  expect_equal(why("branches"), "branched")
  expect_match(why("remote"), "aws")
})

test_that("nothing is read from the store unless previews are on", {
  td  <- mock_targets_data(has_store = TRUE)
  cfg <- mock_cfg(withr::local_tempdir())
  testthat::local_mocked_bindings(
    tar_read_raw = function(...) stop("the store was opened"),
    .package = "targets"
  )
  expect_false(isTRUE(cfg$previews))
  expect_equal(target_previews(td, cfg), list())
})

test_that("with previews on, built targets get a summary and others a reason", {
  td  <- mock_targets_data(has_store = TRUE)
  td$meta$bytes[td$meta$name == "model_fit"] <- 5e8
  cfg <- mock_cfg(withr::local_tempdir())
  cfg$previews <- TRUE
  cfg$preview_max_mb <- 1
  testthat::local_mocked_bindings(
    tar_read_raw = function(name, ...) data.frame(value = 1:3),
    .package = "targets"
  )
  p <- target_previews(td, cfg)
  expect_equal(p$raw_data$kind, "table")
  expect_match(p$model_fit$note, "over the 1.0 MB limit")
})

test_that("a target that cannot be read gets a note, not a failed build", {
  td  <- mock_targets_data(has_store = TRUE)
  cfg <- mock_cfg(withr::local_tempdir())
  cfg$previews <- TRUE
  testthat::local_mocked_bindings(
    tar_read_raw = function(...) stop("no such package"),
    .package = "targets"
  )
  p <- target_previews(td, cfg)
  expect_match(p$raw_data$note, "could not be read")
})

test_that("the viewer carries an object, empty by default", {
  tmp <- withr::local_tempdir(); cfg <- mock_cfg(tmp); setup_site_dirs(cfg)
  generate_viewer(mock_targets_data(), character(), cfg, pkg_name = "P")
  html <- paste(readLines(file.path(cfg$site_path, "viewer.html"), warn = FALSE),
                collapse = "\n")
  expect_match(html, "const PREVIEWS = {};", fixed = TRUE)
})

test_that("a previewed value reaches the viewer", {
  tmp <- withr::local_tempdir(); cfg <- mock_cfg(tmp); setup_site_dirs(cfg)
  cfg$previews <- TRUE
  testthat::local_mocked_bindings(
    tar_read_raw = function(name, ...) data.frame(sensor = "S-9"),
    .package = "targets"
  )
  generate_viewer(mock_targets_data(has_store = TRUE), character(), cfg, pkg_name = "P")
  html <- paste(readLines(file.path(cfg$site_path, "viewer.html"), warn = FALSE),
                collapse = "\n")
  expect_match(html, "S-9", fixed = TRUE)
})

test_that("a classed object without a tailored summary is described by str()", {
  s <- .summarise_value(structure(list(a = 1:10, b = "x"), class = "custom_fit"))
  expect_equal(s$kind, "other")
  expect_null(s$facts)
  expect_gt(length(s$structure), 1L)
  expect_lte(length(s$structure), 14L)
  expect_true(all(nchar(s$structure) <= 80L))

  f <- .summarise_value(factor(c("a", "b", "a")))
  expect_equal(f$kind, "vector")
  expect_equal(f$levels, 2L)
})

test_that("describing an object does not print or draw it", {
  printed <- FALSE
  obj <- structure(list(a = 1), class = "noisy")
  registerS3method("print", "noisy", function(x, ...) printed <<- TRUE)
  .summarise_value(obj)
  expect_false(printed)
})

test_that("an object that cannot be described gives no lines, not an error", {
  bad <- structure(list(), class = "explodes")
  registerS3method("str", "explodes", function(object, ...) stop("no"))
  expect_equal(.structure_lines(bad), character())
})

fact <- function(s, label) {
  hit <- Filter(function(f) f$label == label, s$facts)
  if (length(hit)) hit[[1]]$value else NA_character_
}

test_that("an lm is summarised by formula, fit and coefficients", {
  s <- .summarise_value(stats::lm(mpg ~ wt, data = datasets::mtcars))
  expect_equal(s$class, "lm")
  expect_equal(fact(s, "formula"), "mpg ~ wt")
  expect_equal(fact(s, "observations"), "32")
  expect_match(fact(s, "R\u00b2"), "^0\\.75")
  expect_equal(vapply(s$coefficients$columns, `[[`, "", "name")[1:2], c("term", "Estimate"))
  expect_equal(s$coefficients$head[[1]][1], "(Intercept)")
  expect_null(s$structure)       # str() is only the fallback
})

test_that("a glm reports its family and deviance", {
  s <- .summarise_value(stats::glm(am ~ wt, data = datasets::mtcars, family = stats::binomial()))
  expect_match(fact(s, "family"), "binomial \\(logit link\\)")
  expect_false(is.na(fact(s, "residual deviance")))
  expect_false(is.na(fact(s, "AIC")))
})

test_that("a test result gives its statistic, p-value and method", {
  s <- .summarise_value(stats::t.test(datasets::mtcars$mpg, mu = 20))
  expect_match(fact(s, "test"), "t-test")
  expect_false(is.na(fact(s, "t")))
  expect_false(is.na(fact(s, "p-value")))
  expect_false(is.na(fact(s, "confidence interval")))
})

test_that("a plot is described by its layers and labels, without being drawn", {
  plot <- structure(list(
    layers = list(list(geom = structure(list(), class = c("GeomPoint", "Geom"))),
                  list(geom = structure(list(), class = c("GeomSmooth", "Geom")))),
    labels = list(title = "Mileage", x = "Weight", y = "mpg"),
    facet = structure(list(), class = c("FacetNull", "Facet"))
  ), class = c("gg", "ggplot"))
  registerS3method("print", "ggplot", function(x, ...) stop("drawn"))
  s <- .summarise_value(plot)
  expect_equal(fact(s, "layers"), "Point, Smooth")
  expect_equal(fact(s, "title"), "Mileage")
  expect_true(is.na(fact(s, "facets")))
})

test_that("a time series gives its span and frequency", {
  s <- .summarise_value(stats::ts(1:24, start = c(2020, 1), frequency = 12))
  expect_equal(fact(s, "start"), "2020-1")
  expect_equal(fact(s, "end"), "2021-12")
  expect_equal(fact(s, "frequency"), "12")
})

test_that("vectors get a few describing numbers", {
  expect_equal(fact(.summarise_value(c(1, 5, NA, 9)), "max"), "9")
  expect_equal(fact(.summarise_value(c(1, 5, NA, 9)), "missing"), "1")
  d <- .summarise_value(as.Date(c("2024-03-01", "2025-01-15")))
  expect_equal(c(fact(d, "from"), fact(d, "to")), c("2024-03-01", "2025-01-15"))
  expect_equal(fact(.summarise_value(c("a", "b", "a")), "distinct"), "2")
  expect_equal(fact(.summarise_value(c(TRUE, FALSE, TRUE)), "TRUE"), "2")
})

test_that("a model that cannot be summarised falls back to str()", {
  bad <- structure(list(), class = c("lm"))
  s <- .summarise_value(bad)
  expect_equal(s$kind, "other")
  expect_null(s$facts)
})
