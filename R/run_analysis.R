# =============================================================================
# Song popularity: stacked ensemble under a stricter validation design (post-assessment)
#
# Run from the project root:  Rscript R/run_analysis.R
#
# Two validation designs are run on the same cleaned data with the same seed,
# so their test results can be compared directly:
#
#   A_original_design  The design of the submitted coursework: MICE imputation
#                      on all rows (outcome and future test rows included), then
#                      a random 75/25 split and random 5-fold CV.
#   C_grouped_split    The corrected pipeline: split first, grouped by song_name
#                      so that rows sharing a song name cannot appear
#                      in both training and test data; grouped 5-fold CV; and
#                      imputation (median / mode) re-estimated inside every
#                      resample from the analysis data only.
#
# Unlike the coursework, the portfolio version uses the whole cleaned dataset
# rather than a personalised 70% subsample.
# =============================================================================

suppressPackageStartupMessages({
  library(tidyverse)
  library(tidymodels)
  library(stacks)
  library(mice)
  library(DALEX)
  library(DALEXtra)
  library(patchwork)
})
tidymodels_prefer()
source("R/functions.R")

SEED      <- 2025
GRID_SIZE <- as.integer(Sys.getenv("GRID_SIZE", "10"))   # smaller values for a quick smoke test
V_FOLDS   <- 5
DATA_PATH <- file.path("data", "song_data.csv")
OUT_TAB   <- file.path("results", "tables")
OUT_FIG   <- file.path("results", "figures")
dir.create(OUT_TAB, recursive = TRUE, showWarnings = FALSE)
dir.create(OUT_FIG, recursive = TRUE, showWarnings = FALSE)

if (requireNamespace("future", quietly = TRUE)) {
  future::plan(future::multisession, workers = max(1, parallel::detectCores()))
}
t_start <- Sys.time()

# ---- 1. Read and clean (row-wise rules only, safe before splitting) ---------
raw     <- read_songs(DATA_PATH)
cleaned <- clean_songs(raw)
songs   <- cleaned$data
write_csv(cleaned$log, file.path(OUT_TAB, "cleaning_log.csv"))
message("Cleaned data: ", nrow(songs), " rows")

predictors <- setdiff(required_columns, c("song_name", "song_popularity"))
n_names    <- n_distinct(songs$song_name)
dup_info   <- tibble(rows = nrow(songs), distinct_song_names = n_names,
                     rows_sharing_a_name = sum(duplicated(songs$song_name) |
                                               duplicated(songs$song_name, fromLast = TRUE)))
write_csv(dup_info, file.path(OUT_TAB, "repeated_song_names.csv"))

# ---- 2. Model specifications (same model types as the coursework) -----------
specs <- list(
  random_forest = rand_forest(mtry = tune(), min_n = tune(), trees = 500) |>
    set_engine("ranger") |> set_mode("regression"),
  xgboost = boost_tree(trees = 500, tree_depth = tune(), min_n = tune(),
                       learn_rate = tune(), loss_reduction = tune()) |>
    set_engine("xgboost") |> set_mode("regression"),
  elastic_net = linear_reg(penalty = tune(), mixture = tune()) |>
    set_engine("glmnet"),
  knn = nearest_neighbor(neighbors = tune(), weight_func = tune(), dist_power = tune()) |>
    set_engine("kknn") |> set_mode("regression")
)
param_ranges <- list(
  random_forest = function(p) p |> update(mtry = mtry(c(3, 12)), min_n = min_n(c(2, 20))),
  xgboost       = function(p) p |> update(tree_depth = tree_depth(c(3, 10)), min_n = min_n(c(2, 20)),
                                          learn_rate = learn_rate(c(-3, -1)),
                                          loss_reduction = loss_reduction(c(-5, 1))),
  elastic_net   = function(p) p |> update(penalty = penalty(c(-5, 0)), mixture = mixture(c(0, 1))),
  knn           = function(p) p |> update(neighbors = neighbors(c(5, 50)), dist_power = dist_power(c(1, 2)))
)

make_recipe <- function(train, impute) {
  rec <- recipe(song_popularity ~ ., data = train) |>
    update_role(song_name, new_role = "id")
  if (impute) rec <- rec |>
      step_impute_median(all_numeric_predictors()) |>
      step_impute_mode(all_nominal_predictors())
  rec |>
    step_dummy(all_nominal_predictors(), one_hot = TRUE) |>
    step_zv(all_predictors()) |>
    step_normalize(all_numeric_predictors()) |>
    step_corr(all_numeric_predictors(), threshold = 0.95)
}

# ---- 3. One complete design: split, tune, stack, evaluate -------------------
run_design <- function(design) {
  message("\n=== Design ", design, " ===")
  set.seed(SEED)
  if (design == "A_original_design") {
    # Coursework design: MICE on all rows, outcome included, before the split
    imp_in <- songs |> select(-song_name)
    cache <- file.path("cache", sprintf("mice_all_rows_seed%d.rds", SEED))   # MICE is slow; cache it
    if (file.exists(cache)) imp <- readRDS(cache) else {
      imp <- mice(imp_in, m = 5, maxit = 10, printFlag = FALSE, seed = SEED)
      dir.create("cache", showWarnings = FALSE); saveRDS(imp, cache)
    }
    d <- complete(imp, 1) |> mutate(song_name = songs$song_name)
    split <- initial_split(d, prop = 0.75, strata = song_popularity)
    train <- training(split); test <- testing(split)
    folds <- vfold_cv(train, v = V_FOLDS, strata = song_popularity)
    rec <- make_recipe(train, impute = FALSE)
  } else {
    split <- group_initial_split(songs, group = song_name, prop = 0.75)
    train <- training(split); test <- testing(split)
    folds <- group_vfold_cv(train, group = song_name, v = V_FOLDS)
    rec <- make_recipe(train, impute = TRUE)
  }

  ctrl <- control_stack_grid()
  metrics <- metric_set(rmse, rsq, mae)
  tuned <- imap(specs, function(spec, nm) {
    wf <- workflow() |> add_recipe(rec) |> add_model(spec)
    params <- param_ranges[[nm]](extract_parameter_set_dials(wf))
    params <- finalize(params, train |> select(-song_popularity, -song_name))
    set.seed(SEED)
    grid <- grid_space_filling(params, size = GRID_SIZE, type = "latin_hypercube")
    t0 <- Sys.time()
    res <- tune_grid(wf, resamples = folds, grid = grid, metrics = metrics, control = ctrl)
    message(sprintf("  %-13s tuned in %.1f min", nm, as.numeric(difftime(Sys.time(), t0, units = "mins"))))
    res
  })

  cv_best <- imap_dfr(tuned, ~ show_best(.x, metric = "rmse", n = 1) |>
                        transmute(design = design, model = .y, cv_rmse = mean, cv_rmse_se = std_err))

  # Final single models refitted on the training set, evaluated once on the test set
  single <- imap_dfr(tuned, function(res, nm) {
    wf <- workflow() |> add_recipe(rec) |> add_model(specs[[nm]]) |>
      finalize_workflow(select_best(res, metric = "rmse"))
    fit <- fit(wf, train)
    test_metrics(test$song_popularity, predict(fit, test)$.pred) |> mutate(model = nm)
  })

  # Baselines: training-mean prediction and ordinary linear regression
  null_pred <- rep(mean(train$song_popularity), nrow(test))
  lm_fit <- workflow() |> add_recipe(rec) |> add_model(linear_reg() |> set_engine("lm")) |> fit(train)
  baselines <- bind_rows(
    test_metrics(test$song_popularity, null_pred) |> mutate(model = "baseline_mean"),
    test_metrics(test$song_popularity, predict(lm_fit, test)$.pred) |> mutate(model = "baseline_linear")
  )

  # Stacked ensemble
  set.seed(SEED)
  st <- stacks()
  for (nm in names(tuned)) st <- add_candidates(st, tuned[[nm]], name = nm)
  blend <- blend_predictions(st, penalty = 10^seq(-3, 0, length.out = 20))
  ens <- fit_members(blend)
  ens_pred <- predict(ens, test)$.pred
  stack_row <- test_metrics(test$song_popularity, ens_pred) |> mutate(model = "stacked_ensemble")
  member_weights <- tryCatch(
    autoplot(blend, type = "weights")$data |> mutate(design = design),
    error = function(e) tibble())

  list(
    test = bind_rows(stack_row, single, baselines) |>
      mutate(design = design, n_train = nrow(train), n_test = nrow(test), .before = 1),
    cv = cv_best, ens = ens, train = train, test_data = test, rec = rec, tuned = tuned,
    ens_pred = ens_pred, member_weights = member_weights
  )
}

designs <- c("A_original_design", "C_grouped_split")
runs <- set_names(map(designs, run_design), designs)

test_all <- map_dfr(runs, "test")
cv_all   <- map_dfr(runs, "cv")
write_csv(test_all, file.path(OUT_TAB, "test_metrics_by_design.csv"))
write_csv(cv_all,   file.path(OUT_TAB, "cv_rmse_by_design.csv"))
write_csv(map_dfr(runs, "member_weights"), file.path(OUT_TAB, "stack_member_weights.csv"))

# Leakage check: shared song names between training and test sets
leak <- map_dfr(runs, function(r) tibble(
  test_rows_whose_name_is_in_training = sum(r$test_data$song_name %in% r$train$song_name),
  n_test = nrow(r$test_data)), .id = "design")
write_csv(leak, file.path(OUT_TAB, "train_test_name_overlap.csv"))

# ---- 4. Missing-data analysis and pooled regression (training data, design C)
trainC <- runs$C_grouped_split$train
miss_tests <- map_dfr(c("Energy", "Acousticness", "Duration_ms", "Danceability"),
                      ~ missingness_test(trainC, .x))
write_csv(miss_tests, file.path(OUT_TAB, "missingness_tests_training.csv"))

imp_train <- mice(trainC |> select(-song_name), m = 5, maxit = 10, printFlag = FALSE, seed = SEED)
pooled <- summary(pool(with(imp_train, lm(song_popularity ~ Duration_ms + Acousticness + Danceability +
                                            Energy + Instrumentalness + Liveness + Loudness +
                                            Speechiness + Tempo + Audio_valence))))
write_csv(as_tibble(pooled), file.path(OUT_TAB, "pooled_regression_training.csv"))

# ---- 5. Interpretation of the corrected ensemble (design C) -----------------
rc <- runs$C_grouped_split
set.seed(SEED)
expl <- explain_tidymodels(rc$ens, data = rc$test_data |> select(-song_popularity),
                           y = rc$test_data$song_popularity, label = "stacked ensemble",
                           verbose = FALSE)
vi <- model_parts(expl, loss_function = loss_root_mean_square, B = 10, N = 1000)
vi_tab <- as_tibble(vi) |> filter(!variable %in% c("_full_model_", "_baseline_", "song_name")) |>
  group_by(variable) |> summarise(rmse_increase = mean(dropout_loss) -
                                    mean(as_tibble(vi)$dropout_loss[as_tibble(vi)$variable == "_full_model_"]),
                                  .groups = "drop") |>
  arrange(desc(rmse_increase))
write_csv(vi_tab, file.path(OUT_TAB, "permutation_importance_design_C.csv"))
top_vars <- head(vi_tab$variable[vi_tab$variable %in% predictors &
                                   map_lgl(vi_tab$variable, ~ is.numeric(rc$train[[.x]]))], 4)
pdp <- model_profile(expl, variables = top_vars, N = 500)

# ---- 6. Figures --------------------------------------------------------------
theme_set(theme_minimal(base_size = 11))
lab_design <- c(A_original_design = "Original design (MICE on all rows, random split)",
                C_grouped_split   = "Corrected (grouped by song, in-fold imputation)")

p1 <- test_all |>
  filter(model %in% c("stacked_ensemble", "random_forest", "xgboost", "baseline_linear", "baseline_mean")) |>
  mutate(design = lab_design[design],
         model = fct_reorder(model, rmse)) |>
  ggplot(aes(rmse, model, colour = design)) +
  geom_point(size = 3, position = position_dodge(width = 0.5)) +
  labs(x = "Test RMSE (popularity points, lower is better)", y = NULL, colour = NULL,
       title = "Test error by validation design") +
  theme(legend.position = "bottom")
ggsave(file.path(OUT_FIG, "test_rmse_by_design.png"), p1, width = 8, height = 4.8, dpi = 200)

p2 <- vi_tab |> slice_head(n = 10) |>
  ggplot(aes(rmse_increase, fct_reorder(variable, rmse_increase))) +
  geom_col(fill = "#3b6ea8") +
  labs(x = "Increase in test RMSE when permuted", y = NULL,
       title = "Permutation importance (corrected ensemble, test set)")
ggsave(file.path(OUT_FIG, "permutation_importance.png"), p2, width = 7, height = 4.2, dpi = 200)

p3 <- tibble(truth = rc$test_data$song_popularity, pred = rc$ens_pred) |>
  ggplot(aes(truth, pred)) + geom_point(alpha = 0.15, size = 0.8) +
  geom_abline(linetype = 2, colour = "firebrick") + coord_equal() +
  labs(x = "Observed popularity", y = "Predicted popularity",
       title = "Corrected ensemble: predicted vs observed (test set)")
ggsave(file.path(OUT_FIG, "predicted_vs_observed.png"), p3, width = 5.5, height = 5.5, dpi = 200)

p4 <- plot(pdp) + labs(title = "Partial dependence (corrected ensemble)", subtitle = NULL)
ggsave(file.path(OUT_FIG, "partial_dependence.png"), p4, width = 8, height = 5, dpi = 200)

p5 <- trainC |> mutate(Energy_missing = if_else(is.na(Energy), "Energy missing", "Energy observed")) |>
  ggplot(aes(song_popularity, after_stat(density), fill = Energy_missing)) +
  geom_histogram(bins = 30, alpha = 0.6, position = "identity") +
  labs(x = "Song popularity", y = "Density", fill = NULL,
       title = "Popularity by Energy missingness (training data)") +
  theme(legend.position = "bottom")
ggsave(file.path(OUT_FIG, "missingness_vs_popularity.png"), p5, width = 7, height = 4.2, dpi = 200)

# ---- 7. Generated summary (no hard-coded numbers) ----------------------------
fmt <- function(x, d = 2) formatC(x, format = "f", digits = d)
best <- function(dz) test_all |> filter(design == dz, model == "stacked_ensemble")
summary_lines <- c(
  "# Generated results summary",
  "",
  describe_correlations(trainC),
  "",
  sprintf("Energy missing vs observed (training data): mean popularity %s vs %s, Welch t = %s, p = %s.",
          fmt(miss_tests$mean_missing[1], 1), fmt(miss_tests$mean_observed[1], 1),
          fmt(miss_tests$t[1], 1), format.pval(miss_tests$p_value[1], digits = 3)),
  "",
  map_chr(designs, function(dz) sprintf("%s: stacked ensemble test RMSE %s, R2 %s (n_test = %d).",
                                         dz, fmt(best(dz)$rmse), fmt(best(dz)$rsq, 3), best(dz)$n_test)),
  "",
  sprintf("Test rows whose song name also appears in training: %s.",
          paste(sprintf("%s %d/%d", leak$design, leak$test_rows_whose_name_is_in_training, leak$n_test),
                collapse = "; ")),
  "",
  sprintf("Top permutation-importance predictors (design C): %s.", paste(head(vi_tab$variable, 4), collapse = ", ")),
  "",
  sprintf("Total run time: %.1f min.", as.numeric(difftime(Sys.time(), t_start, units = "mins")))
)
writeLines(summary_lines, file.path("results", "results_summary.md"))
writeLines(capture.output(sessionInfo()), file.path("results", "session_info.txt"))
cat(summary_lines, sep = "\n")
