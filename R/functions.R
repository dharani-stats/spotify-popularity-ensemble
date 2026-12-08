# Helper functions for the song-popularity analysis (post-assessment portfolio version).
# Sourced by R/run_analysis.R and by the tests in tests/testthat/.

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
})

# Columns that the analysis expects in the raw file
required_columns <- c(
  "song_name", "song_popularity", "Duration_ms", "Acousticness", "Danceability",
  "Energy", "Instrumentalness", "Key", "Liveness", "Loudness", "Audio_mode",
  "Speechiness", "Tempo", "Time_signature", "Audio_valence"
)

#' Read the raw file and check its columns
read_songs <- function(path) {
  if (!file.exists(path)) {
    stop("Data file not found: ", path, ". See data/README.md.", call. = FALSE)
  }
  raw <- utils::read.csv(path, stringsAsFactors = FALSE)
  missing <- setdiff(required_columns, names(raw))
  if (length(missing) > 0) {
    stop("Missing columns: ", paste(missing, collapse = ", "), call. = FALSE)
  }
  raw
}

#' Clean the raw data.
#'
#' Row-wise rules only, so it is safe to apply before splitting:
#' exact duplicates are removed and physically impossible values are set to NA.
#' Returns a list with the cleaned data and a log of what was changed.
clean_songs <- function(raw) {
  n0 <- nrow(raw)
  d <- dplyr::distinct(raw)
  log <- tibble::tibble(step = "exact duplicates removed", n = n0 - nrow(d))

  rules <- list(
    "Duration_ms < 10 s or > 15 min" = function(x) x$Duration_ms < 10000 | x$Duration_ms > 900000,
    "Acousticness outside [0, 1]"    = function(x) x$Acousticness < 0 | x$Acousticness > 1,
    "Tempo < 0"                      = function(x) x$Tempo < 0,
    "Time_signature == 0"            = function(x) x$Time_signature == 0
  )
  cols <- c("Duration_ms", "Acousticness", "Tempo", "Time_signature")
  for (i in seq_along(rules)) {
    bad <- rules[[i]](d)
    bad[is.na(bad)] <- FALSE
    d[[cols[i]]][bad] <- NA
    log <- dplyr::bind_rows(log, tibble::tibble(step = paste("set to NA:", names(rules)[i]), n = sum(bad)))
  }

  d <- d |>
    dplyr::mutate(
      Key            = factor(Key, levels = 0:11),
      Audio_mode     = factor(Audio_mode, levels = c(0, 1)),
      Time_signature = factor(Time_signature)
    )
  list(data = d, log = log)
}

#' Welch t-test of the outcome by missingness of one predictor
missingness_test <- function(d, variable, outcome = "song_popularity") {
  miss <- is.na(d[[variable]])
  tt <- stats::t.test(d[[outcome]][!miss], d[[outcome]][miss])
  tibble::tibble(
    variable = variable,
    n_observed = sum(!miss), n_missing = sum(miss),
    mean_observed = mean(d[[outcome]][!miss]), mean_missing = mean(d[[outcome]][miss]),
    t = unname(tt$statistic), p_value = tt$p.value
  )
}

#' Test-set metrics in one row
test_metrics <- function(truth, estimate) {
  tibble::tibble(
    rmse = sqrt(mean((truth - estimate)^2)),
    rsq  = stats::cor(truth, estimate)^2,
    mae  = mean(abs(truth - estimate))
  )
}

#' Write a sentence from computed values, so that no number in the text is hard-coded
describe_correlations <- function(d, outcome = "song_popularity", top = 3) {
  num <- d |> dplyr::select(where(is.numeric)) |> tidyr::drop_na()
  r <- stats::cor(num)[, outcome]
  r <- sort(r[names(r) != outcome], decreasing = TRUE, na.last = NA)
  strongest <- r[order(-abs(r))][seq_len(top)]
  sprintf("Largest |r| with %s: %s. Maximum |r| = %.2f.",
          outcome,
          paste(sprintf("%s (%.2f)", names(strongest), strongest), collapse = ", "),
          max(abs(r)))
}
