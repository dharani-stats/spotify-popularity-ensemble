# Tests for the cleaning and reporting helpers (run: testthat::test_dir("tests/testthat"))
source(file.path("..", "..", "R", "functions.R"), chdir = TRUE)

toy <- function() {
  data.frame(
    song_name = c("a", "a", "b", "c", "d"),
    song_popularity = c(50, 50, 10, 70, 30),
    Duration_ms = c(200000, 200000, -5, 2e6, 180000),
    Acousticness = c(0.5, 0.5, 1.4, 0.2, NA),
    Danceability = c(0.5, 0.5, 0.6, 0.7, 0.8),
    Energy = c(0.4, 0.4, NA, 0.9, 0.1),
    Instrumentalness = 0, Key = c(1, 1, 2, 11, 0), Liveness = 0.1, Loudness = -5,
    Audio_mode = c(1, 1, 0, 1, 0), Speechiness = 0.05,
    Tempo = c(120, 120, -3, 100, 90), Time_signature = c(4, 4, 0, 3, 4), Audio_valence = 0.5
  )
}

test_that("exact duplicates are removed and logged", {
  out <- clean_songs(toy())
  expect_equal(nrow(out$data), 4)
  expect_equal(out$log$n[out$log$step == "exact duplicates removed"], 1)
})

test_that("impossible values become NA and are counted", {
  d <- clean_songs(toy())$data
  expect_true(is.na(d$Duration_ms[d$song_name == "b"]))   # negative
  expect_true(is.na(d$Duration_ms[d$song_name == "c"]))   # longer than 15 minutes
  expect_true(is.na(d$Acousticness[d$song_name == "b"]))  # > 1
  expect_true(is.na(d$Tempo[d$song_name == "b"]))
  expect_true(is.na(d$Time_signature[d$song_name == "b"]))
  expect_equal(d$Duration_ms[d$song_name == "a"], 200000)  # valid value untouched
})

test_that("categorical audio features become factors", {
  d <- clean_songs(toy())$data
  expect_s3_class(d$Key, "factor")
  expect_s3_class(d$Audio_mode, "factor")
  expect_equal(nlevels(d$Key), 12)
})

test_that("test metrics are correct", {
  m <- test_metrics(c(1, 2, 3, 4), c(1, 2, 3, 5))
  expect_equal(m$rmse, 0.5)
  expect_equal(m$mae, 0.25)
})

test_that("read_songs fails clearly on missing columns", {
  f <- tempfile(fileext = ".csv")
  utils::write.csv(data.frame(x = 1), f, row.names = FALSE)
  expect_error(read_songs(f), "Missing columns")
})
