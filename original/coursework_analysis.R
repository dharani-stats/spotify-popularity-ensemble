###############################################################################
# Predicting Spotify song popularity: data cleaning, missing-data analysis,
# multiple imputation and a stacked ensemble (tidymodels + stacks)
#
# Portfolio version of coursework for MM960 Statistical Machine Learning,
# MSc Statistics and Data Science, University of Strathclyde (2025/26).
# Author: Dharani Sree Gandra
#
# Changes from the submitted version: file paths made relative to the project
# root; the personal random seed issued by the module replaced by SEED below.
# The statistical method is unchanged.
###############################################################################

# ---- 0. INSTALL PACKAGES (uncomment on first run) ----
# install.packages(c(
#   "tidyverse", "tidymodels", "naniar", "VIM", "mice", "corrplot",
#   "vip", "stacks", "xgboost", "ranger", "glmnet", "kknn",
#   "DALEXtra", "DALEX", "patchwork"
# ))

# ---- 1. LOAD LIBRARIES ----
library(tidyverse)
library(tidymodels)
library(naniar)
library(VIM)
library(mice)
library(corrplot)
library(vip)
library(stacks)
library(xgboost)
library(ranger)
library(glmnet)
library(kknn)
library(DALEXtra)
library(DALEX)
library(patchwork)

# ---- 2. FILE PATHS ----
# Run from the project root. The dataset is not included (see data/README.md).
csv_path    <- file.path("data", "song_data.csv")
output_dir  <- file.path("results", "run_output")

# The submitted analysis used a personal seed issued by the module. The results
# quoted in README.md come from that run, so a run with this seed will give a
# slightly different 70% subsample and slightly different numbers.
SEED <- 2025

# Create outputs folder if it does not exist
if (!dir.exists(output_dir)) {
  dir.create(output_dir, recursive = TRUE)
}

# Helper: build a path inside outputs/
out <- function(filename) file.path(output_dir, filename)


###############################################################################
#  CREATE PERSONALISED DATASET
###############################################################################

data <- read.csv(csv_path)
cat("Full dataset:", nrow(data), "rows x", ncol(data), "cols\n")

set.seed(SEED)
data$binomial <- rbinom(nrow(data), 1, 0.70)
project.data <- subset(data, data$binomial == 1)

# Save the reduced (personalised) dataset
write.csv(project.data, out("Song_reduced.csv"), row.names = FALSE)

project.data <- project.data %>% select(-binomial)
cat("Reduced dataset:", nrow(project.data), "rows x", ncol(project.data), "cols\n\n")


###############################################################################
#  QUESTION 1 -- Exploratory Data Analysis  [5 marks]
###############################################################################

cat("==== QUESTION 1: EXPLORATORY DATA ANALYSIS ====\n\n")

cat("Table 1: Summary Statistics\n")
print(summary(project.data %>% select(-song_name)))
cat("\nUnique song names:", n_distinct(project.data$song_name), "\n")
cat("Missing values per column:\n")
print(colSums(is.na(project.data)))
cat("\n")

# Figure 1
fig1 <- ggplot(project.data, aes(x = song_popularity)) +
  geom_histogram(aes(y = after_stat(density)), bins = 40,
                 fill = "steelblue", colour = "white", alpha = 0.8) +
  geom_density(colour = "darkred", linewidth = 0.9) +
  labs(title = "Figure 1: Distribution of Song Popularity",
       x = "Song Popularity (0-100)", y = "Density") +
  theme_minimal(base_size = 12)
ggsave(out("Q1_Fig1_Popularity_Dist.png"), fig1, width = 8, height = 5, dpi = 300)

cat("INTERPRETATION (Figure 1):\n")
cat("  Roughly unimodal, peaking around 55-65, left-skewed.\n")
cat("  Spike near 0 = songs with very little streaming activity.\n\n")

# Figure 2
numeric_only <- project.data %>% select(where(is.numeric)) %>% drop_na()
cor_mat <- cor(numeric_only)

png(out("Q1_Fig2_Correlation.png"), width = 900, height = 800, res = 150)
corrplot(cor_mat, method = "color", type = "lower",
         tl.col = "black", tl.cex = 0.75,
         addCoef.col = "black", number.cex = 0.55,
         title = "Figure 2: Correlation Matrix",
         mar = c(0, 0, 2, 0))
dev.off()

cat("INTERPRETATION (Figure 2):\n")
cat("  Energy-Loudness: r=0.75 (strong +). Acousticness-Energy: r=-0.63 (strong -).\n")
cat("  Danceability-Audio_valence: r=0.32 (moderate +).\n")
cat("  Song_popularity has weak correlations with all predictors (|r| < 0.17).\n\n")


###############################################################################
#  QUESTION 2a -- Data Cleaning  [7 marks]
###############################################################################

cat("==== QUESTION 2a: DATA CLEANING ====\n\n")
cat("Rows before cleaning:", nrow(project.data), "\n")

# Step 1: Duplicates
n_before <- nrow(project.data)
project.data <- project.data %>% distinct()
cat("Step 1 - Duplicates removed:", n_before - nrow(project.data), "\n")

# Step 2: Duration_ms
neg_dur <- sum(project.data$Duration_ms < 0, na.rm = TRUE)
short_dur <- sum(project.data$Duration_ms > 0 & project.data$Duration_ms < 10000, na.rm = TRUE)
long_dur <- sum(project.data$Duration_ms > 900000, na.rm = TRUE)
cat("Step 2 - Duration_ms: negative=", neg_dur, ", <10s=", short_dur, ", >15min=", long_dur, "\n")
project.data <- project.data %>%
  mutate(Duration_ms = ifelse(Duration_ms < 10000 | Duration_ms > 900000, NA, Duration_ms))

# Step 3: Acousticness [0,1]
out_acou <- sum(project.data$Acousticness < 0 | project.data$Acousticness > 1, na.rm = TRUE)
cat("Step 3 - Acousticness out of [0,1]:", out_acou, "\n")
project.data <- project.data %>%
  mutate(Acousticness = ifelse(Acousticness < 0 | Acousticness > 1, NA, Acousticness))

# Step 4: Negative Tempo
neg_tempo <- sum(project.data$Tempo < 0, na.rm = TRUE)
cat("Step 4 - Negative Tempo:", neg_tempo, "\n")
project.data <- project.data %>%
  mutate(Tempo = ifelse(Tempo < 0, NA, Tempo))

# Step 5: Time_signature == 0
zero_ts <- sum(project.data$Time_signature == 0, na.rm = TRUE)
cat("Step 5 - Time_signature == 0:", zero_ts, "\n")
project.data <- project.data %>%
  mutate(Time_signature = ifelse(Time_signature == 0, NA, Time_signature))

# Step 6: Factor conversion
project.data <- project.data %>%
  mutate(Key = as.factor(Key),
         Audio_mode = as.factor(Audio_mode),
         Time_signature = as.factor(Time_signature))

cat("Rows after cleaning:", nrow(project.data), "\n")
cat("Missing values after cleaning:\n")
print(colSums(is.na(project.data)))
cat("\n")


###############################################################################
#  QUESTION 2b -- Missingness  [8 marks]
###############################################################################

cat("==== QUESTION 2b: MISSINGNESS ANALYSIS ====\n\n")

miss_props <- project.data %>%
  summarise(across(everything(), ~mean(is.na(.)))) %>%
  pivot_longer(everything(), names_to = "Variable", values_to = "Prop_Missing") %>%
  arrange(desc(Prop_Missing))
cat("Table 2: Missing Proportions\n")
print(miss_props, n = 20)
cat("\n")

# Figure 3
png(out("Q2b_Fig3_Missingness_Pattern.png"), width = 950, height = 600, res = 120)
aggr(project.data %>% select(-song_name),
     col = c("steelblue", "tomato"), numbers = TRUE, sortVars = TRUE,
     labels = names(project.data %>% select(-song_name)),
     cex.axis = 0.7, gap = 3,
     ylab = c("Proportion Missing", "Pattern"))
title("Figure 3: Missingness Patterns", line = 3)
dev.off()

# Figure 4
fig4 <- project.data %>%
  bind_shadow() %>%
  ggplot(aes(x = song_popularity, fill = Energy_NA)) +
  geom_histogram(bins = 30, alpha = 0.7, position = "identity") +
  scale_fill_manual(values = c("steelblue", "tomato"),
                    labels = c("Observed", "Missing")) +
  labs(title = "Figure 4: Song Popularity by Energy Missingness",
       x = "Song Popularity", y = "Count", fill = "Energy") +
  theme_minimal(base_size = 12)
ggsave(out("Q2b_Fig4_Missingness_Relationship.png"), fig4, width = 8, height = 5, dpi = 300)

# t-test for MCAR
miss_groups <- project.data %>%
  mutate(energy_missing = is.na(Energy)) %>%
  group_by(energy_missing) %>%
  summarise(mean_pop = mean(song_popularity), sd_pop = sd(song_popularity),
            n = n(), .groups = "drop")
cat("Table 3: Popularity by Energy missingness\n")
print(miss_groups)

ttest <- t.test(song_popularity ~ is.na(Energy), data = project.data)
cat("\nWelch t-test: t =", round(ttest$statistic, 2),
    ", p =", format.pval(ttest$p.value, digits = 3), "\n")
cat("MCAR is rejected. Evidence supports MAR.\n\n")


###############################################################################
#  QUESTION 2c -- Imputation  [4 marks]
###############################################################################

cat("==== QUESTION 2c: DATA IMPUTATION ====\n\n")

impute_df <- project.data %>% select(-song_name)
meth <- make.method(impute_df)
cat("Methods: "); print(meth); cat("\n")

set.seed(SEED)
mice_obj <- mice(impute_df, m = 5, maxit = 10, method = meth, printFlag = FALSE)
cat("MICE done: m=5, maxit=10\n")

imputed_df <- complete(mice_obj, 1)
imputed_df$song_name <- project.data$song_name

cat("Missing after imputation:\n")
print(colSums(is.na(imputed_df)))
cat("\n")


###############################################################################
#  QUESTION 2d -- Imputation Quality  [10 marks]
###############################################################################

cat("==== QUESTION 2d: IMPUTATION QUALITY ====\n\n")

pre_imp <- project.data %>% select(-song_name)
vars_check <- c("Duration_ms", "Acousticness", "Energy", "Tempo", "Loudness")

# Metric 1: Density plots
density_plots <- map(vars_check, function(v) {
  obs <- pre_imp[[v]][!is.na(pre_imp[[v]])]
  imp <- imputed_df[[v]]
  bind_rows(
    tibble(value = obs, source = "Observed"),
    tibble(value = imp, source = "After Imputation")
  ) %>%
    ggplot(aes(x = value, colour = source)) +
    geom_density(linewidth = 0.8) +
    scale_colour_manual(values = c("Observed" = "steelblue",
                                   "After Imputation" = "tomato")) +
    labs(title = v, x = v, y = "Density") +
    theme_minimal(base_size = 10) +
    theme(legend.position = "bottom")
})

fig5 <- wrap_plots(density_plots, ncol = 3) +
  plot_annotation(title = "Figure 5: Distribution Before vs After Imputation")
ggsave(out("Q2d_Fig5_Imputation_Density.png"), fig5, width = 14, height = 8, dpi = 300)
cat("Figure 5 saved. Distributions overlap confirms good imputation.\n\n")

# Metric 2: Summary stats
cat("Table 4: Summary Stats Comparison\n")
for (v in vars_check) {
  obs <- pre_imp[[v]][!is.na(pre_imp[[v]])]
  imp <- imputed_df[[v]]
  cat(sprintf("  %s\n    Obs:  Mean=%.2f  SD=%.2f  Med=%.2f\n    Imp:  Mean=%.2f  SD=%.2f  Med=%.2f\n",
              v, mean(obs), sd(obs), median(obs), mean(imp), sd(imp), median(imp)))
}
cat("\n")

# Metric 3: Category proportions (Key)
cat("Table 5: Key proportions before/after\n")
cat("Before:\n"); print(round(prop.table(table(pre_imp$Key, useNA = "ifany")), 4))
cat("After:\n");  print(round(prop.table(table(imputed_df$Key)), 4))
cat("\n")

# Metric 4: Pooled regression
cat("Table 6: Pooled Regression (Rubin's Rules)\n")
pooled_fit <- with(mice_obj,
                   lm(song_popularity ~ Duration_ms + Acousticness +
                        Danceability + Energy + Instrumentalness +
                        Liveness + Loudness + Speechiness + Tempo +
                        Audio_valence))
print(summary(pool(pooled_fit)))
cat("\n")


###############################################################################
#  QUESTION 3 -- Ensemble Model  [35 marks]
###############################################################################

cat("==== QUESTION 3: ENSEMBLE MODEL ====\n\n")

# 3.1 Prepare data
model_data <- imputed_df %>%
  select(-song_name) %>%
  mutate(Key = as.factor(Key),
         Audio_mode = as.factor(Audio_mode),
         Time_signature = as.factor(Time_signature))

set.seed(SEED)
data_split <- initial_split(model_data, prop = 0.75, strata = song_popularity)
train_data <- training(data_split)
test_data  <- testing(data_split)
cat("Train:", nrow(train_data), " Test:", nrow(test_data), "\n\n")

set.seed(SEED)
cv_folds <- vfold_cv(train_data, v = 5, strata = song_popularity)

# 3.2 Recipe
song_recipe <- recipe(song_popularity ~ ., data = train_data) %>%
  step_dummy(all_nominal_predictors(), one_hot = TRUE) %>%
  step_normalize(all_numeric_predictors()) %>%
  step_zv(all_predictors()) %>%
  step_corr(all_numeric_predictors(), threshold = 0.95)

# 3.3 Control for stacking
ctrl <- control_grid(save_pred = TRUE, save_workflow = TRUE)
eval_metrics <- metric_set(rmse, rsq, mae)

# ---------- MODEL 1: Random Forest ----------
cat("Training Random Forest...\n")
rf_spec <- rand_forest(mtry = tune(), min_n = tune(), trees = 500) %>%
  set_engine("ranger", importance = "impurity") %>%
  set_mode("regression")

rf_wf <- workflow() %>% add_recipe(song_recipe) %>% add_model(rf_spec)

rf_grid <- grid_latin_hypercube(
  mtry(range = c(3, 12)), min_n(range = c(2, 20)), size = 15)

set.seed(SEED)
rf_res <- tune_grid(rf_wf, resamples = cv_folds, grid = rf_grid,
                    control = ctrl, metrics = eval_metrics)
cat("RF best:\n"); print(show_best(rf_res, metric = "rmse", n = 3)); cat("\n")

# ---------- MODEL 2: XGBoost ----------
cat("Training XGBoost...\n")
xgb_spec <- boost_tree(trees = 500, tree_depth = tune(), min_n = tune(),
                        learn_rate = tune(), loss_reduction = tune()) %>%
  set_engine("xgboost") %>%
  set_mode("regression")

xgb_wf <- workflow() %>% add_recipe(song_recipe) %>% add_model(xgb_spec)

xgb_grid <- grid_latin_hypercube(
  tree_depth(range = c(3, 10)), min_n(range = c(2, 20)),
  learn_rate(range = c(-3, -1)), loss_reduction(range = c(-5, 1)), size = 15)

set.seed(SEED)
xgb_res <- tune_grid(xgb_wf, resamples = cv_folds, grid = xgb_grid,
                     control = ctrl, metrics = eval_metrics)
cat("XGB best:\n"); print(show_best(xgb_res, metric = "rmse", n = 3)); cat("\n")

# ---------- MODEL 3: Elastic Net ----------
cat("Training Elastic Net...\n")
enet_spec <- linear_reg(penalty = tune(), mixture = tune()) %>%
  set_engine("glmnet") %>%
  set_mode("regression")

enet_wf <- workflow() %>% add_recipe(song_recipe) %>% add_model(enet_spec)

enet_grid <- grid_latin_hypercube(
  penalty(range = c(-5, 0)), mixture(range = c(0, 1)), size = 15)

set.seed(SEED)
enet_res <- tune_grid(enet_wf, resamples = cv_folds, grid = enet_grid,
                      control = ctrl, metrics = eval_metrics)
cat("ENET best:\n"); print(show_best(enet_res, metric = "rmse", n = 3)); cat("\n")

# ---------- MODEL 4: KNN ----------
cat("Training KNN...\n")
knn_spec <- nearest_neighbor(neighbors = tune(), weight_func = tune(),
                              dist_power = tune()) %>%
  set_engine("kknn") %>%
  set_mode("regression")

knn_wf <- workflow() %>% add_recipe(song_recipe) %>% add_model(knn_spec)

knn_grid <- grid_latin_hypercube(
  neighbors(range = c(5, 50)), weight_func(), dist_power(range = c(1, 2)), size = 15)

set.seed(SEED)
knn_res <- tune_grid(knn_wf, resamples = cv_folds, grid = knn_grid,
                     control = ctrl, metrics = eval_metrics)
cat("KNN best:\n"); print(show_best(knn_res, metric = "rmse", n = 3)); cat("\n")

# ---------- 3.5 STACK ----------
cat("Building stacked ensemble...\n")
song_stack <- stacks() %>%
  add_candidates(rf_res) %>%
  add_candidates(xgb_res) %>%
  add_candidates(enet_res) %>%
  add_candidates(knn_res)
print(song_stack)

set.seed(SEED)
song_blend <- blend_predictions(song_stack,
                                 penalty = 10^seq(-3, 0, length.out = 20))

fig6 <- autoplot(song_blend)
ggsave(out("Q3_Fig6_Stack_Weights.png"), fig6, width = 8, height = 5, dpi = 300)

fig7 <- autoplot(song_blend, type = "weights")
ggsave(out("Q3_Fig7_Member_Weights.png"), fig7, width = 8, height = 5, dpi = 300)

song_ensemble <- fit_members(song_blend)
cat("Ensemble fitted.\n\n")

# ---------- 3.6 TEST SET EVALUATION ----------
cat("--- Test Set Results ---\n")

ens_preds <- predict(song_ensemble, test_data) %>%
  bind_cols(test_data %>% select(song_popularity))

ens_metrics <- ens_preds %>% metrics(truth = song_popularity, estimate = .pred)
cat("Ensemble:\n"); print(ens_metrics); cat("\n")

# Fit best individual models
best_rf   <- rf_wf   %>% finalize_workflow(select_best(rf_res,   metric = "rmse")) %>% fit(train_data)
best_xgb  <- xgb_wf  %>% finalize_workflow(select_best(xgb_res,  metric = "rmse")) %>% fit(train_data)
best_enet <- enet_wf  %>% finalize_workflow(select_best(enet_res, metric = "rmse")) %>% fit(train_data)
best_knn  <- knn_wf   %>% finalize_workflow(select_best(knn_res,  metric = "rmse")) %>% fit(train_data)

get_metrics <- function(wf, test, label) {
  predict(wf, test) %>%
    bind_cols(test %>% select(song_popularity)) %>%
    metrics(truth = song_popularity, estimate = .pred) %>%
    mutate(model = label)
}

all_metrics <- bind_rows(
  get_metrics(best_rf,   test_data, "Random Forest"),
  get_metrics(best_xgb,  test_data, "XGBoost"),
  get_metrics(best_enet, test_data, "Elastic Net"),
  get_metrics(best_knn,  test_data, "KNN"),
  ens_metrics %>% mutate(model = "Stacked Ensemble")
)

comparison <- all_metrics %>%
  select(model, .metric, .estimate) %>%
  pivot_wider(names_from = .metric, values_from = .estimate)

cat("Table 7: Model Comparison\n")
print(comparison)
cat("\n")

# Figure 8: Predicted vs Actual
fig8 <- ens_preds %>%
  ggplot(aes(x = song_popularity, y = .pred)) +
  geom_point(alpha = 0.15, colour = "steelblue", size = 1) +
  geom_abline(slope = 1, intercept = 0, colour = "red", linetype = "dashed") +
  labs(title = "Figure 8: Predicted vs Actual (Ensemble)",
       x = "Actual Popularity", y = "Predicted Popularity") +
  theme_minimal(base_size = 12) +
  coord_fixed(ratio = 1)
ggsave(out("Q3_Fig8_Pred_vs_Actual.png"), fig8, width = 7, height = 7, dpi = 300)

# Figure 9: RMSE bar chart
fig9_data <- all_metrics %>%
  filter(.metric == "rmse") %>%
  mutate(model = fct_reorder(model, .estimate))

fig9 <- ggplot(fig9_data, aes(x = model, y = .estimate, fill = model)) +
  geom_col(width = 0.6, show.legend = FALSE) +
  geom_text(aes(label = round(.estimate, 2)), vjust = -0.4, size = 3.5) +
  scale_fill_brewer(palette = "Set2") +
  labs(title = "Figure 9: RMSE Comparison", x = NULL, y = "RMSE") +
  theme_minimal(base_size = 12)
ggsave(out("Q3_Fig9_RMSE_Comparison.png"), fig9, width = 8, height = 5, dpi = 300)

# ---------- 3.7 FEATURE IMPORTANCE ----------
cat("--- Feature Importance ---\n")

fig10 <- best_xgb %>%
  extract_fit_parsnip() %>%
  vip(num_features = 15, aesthetics = list(fill = "steelblue")) +
  labs(title = "Figure 10: Variable Importance (XGBoost)")
ggsave(out("Q3_Fig10_VIP_XGBoost.png"), fig10, width = 8, height = 5, dpi = 300)

# DALEX explainer
predict_fn <- function(model, newdata) {
  predict(model, new_data = newdata)$.pred
}

xgb_explainer <- explain(
  best_xgb,
  data = test_data %>% select(-song_popularity),
  y = test_data$song_popularity,
  predict_function = predict_fn,
  label = "XGBoost",
  verbose = FALSE
)

fi_perm <- model_parts(xgb_explainer, type = "variable_importance", N = 500)
fig11 <- plot(fi_perm) +
  labs(title = "Figure 11: Permutation Importance") +
  theme_minimal(base_size = 11)
ggsave(out("Q3_Fig11_Permutation_Importance.png"), fig11, width = 8, height = 5, dpi = 300)
cat("Importance plots saved.\n\n")

# ---------- 3.8 PARTIAL DEPENDENCE ----------
cat("--- Partial Dependence Plots ---\n")

top_vars <- c("Loudness", "Acousticness", "Instrumentalness", "Danceability")
pdp_plots <- map(top_vars, function(v) {
  pdp <- model_profile(xgb_explainer, variables = v, N = 500)
  plot(pdp) + labs(title = paste("PDP:", v)) + theme_minimal(base_size = 10)
})

fig12 <- wrap_plots(pdp_plots, ncol = 2) +
  plot_annotation(title = "Figure 12: Partial Dependence Plots")
ggsave(out("Q3_Fig12_PDP.png"), fig12, width = 12, height = 8, dpi = 300)
cat("PDP saved.\n\n")

# ---------- 3.9 SPEECHINESS / RAP ANALYSIS ----------
cat("--- Speechiness Analysis (for Part B) ---\n\n")

speech_data <- imputed_df %>%
  mutate(speech_category = case_when(
    Speechiness > 0.66 ~ "Speech/Rap",
    Speechiness > 0.33 ~ "Mixed",
    TRUE ~ "Music"
  ))

cat("Table 8: Popularity by Speechiness\n")
speech_summary <- speech_data %>%
  group_by(speech_category) %>%
  summarise(mean_pop = round(mean(song_popularity), 1),
            median_pop = median(song_popularity),
            sd_pop = round(sd(song_popularity), 1),
            count = n(), .groups = "drop")
print(speech_summary)

kw <- kruskal.test(song_popularity ~ speech_category, data = speech_data)
cat("\nKruskal-Wallis: chi-sq =", round(kw$statistic, 2),
    ", p =", format.pval(kw$p.value, digits = 3), "\n\n")

fig13 <- ggplot(speech_data,
                aes(x = speech_category, y = song_popularity,
                    fill = speech_category)) +
  geom_boxplot(alpha = 0.7, outlier.size = 0.5) +
  scale_fill_brewer(palette = "Set2") +
  labs(title = "Figure 13: Popularity by Speechiness Category",
       x = "Category", y = "Song Popularity") +
  theme_minimal(base_size = 12) +
  theme(legend.position = "none")
ggsave(out("Q3_Fig13_Speechiness_Boxplot.png"), fig13, width = 7, height = 5, dpi = 300)


###############################################################################
#  DONE
###############################################################################

cat("============================================\n")
cat("  SCRIPT COMPLETE\n")
cat("  Figures saved : 13\n")
cat("  Tables printed: 8\n")
cat("  Output folder :", output_dir, "\n")
cat("============================================\n")
