# Predicting Song Popularity with a Stacked Ensemble in R

This project takes a messy Spotify audio-features dataset through to an interpretable predictive model. The steps are:

- data cleaning;
- a formal check of *why* values are missing;
- multiple imputation;
- a tuned stacked ensemble of four models.

It was MSc coursework for Statistical Machine Learning at the University of Strathclyde (2025/26).

![Test-set RMSE by model](results/figures/Q3_Fig9_RMSE_Comparison.png)

## Key findings

| | |
|---|---|
| **Data** | 12,399 songs after removing 845 exact duplicates. Impossible values were set to missing: durations under 10 s or over 15 min, Acousticness outside [0, 1], negative tempo, and a time signature of 0. |
| **Missingness is not random** | Songs with missing Energy had much lower popularity: a mean of 32.2 against 53.5 when observed (Welch t = 22.3, p < 2e-16). MCAR was rejected, which supports MAR and the use of MICE. |
| **Best model** | The stacked ensemble had test RMSE 19.03, R² 0.201 and MAE 14.9 (25% hold-out, 3,102 songs). |
| **Honest comparison** | The ensemble was only slightly better than a tuned random forest alone (RMSE 19.12, R² 0.200), which dominated the stack. Audio features explain only about 20% of the variation in popularity. |
| **Drivers** | Permutation importance ranked Instrumentalness, Loudness and Energy highest. Partial dependence showed louder, more danceable, less instrumental tracks predicted as more popular. |

## Approach

1. **Exploration.** Distribution of popularity and a correlation matrix. No single feature has |r| > 0.17 with popularity.
2. **Cleaning.** Duplicates were removed and out-of-range values recoded to `NA`. Categorical audio features were converted to factors.
3. **Missing-data analysis.**
   - Missingness patterns were examined with `VIM` and `naniar`.
   - A test was run on whether Energy's missingness depends on popularity.
4. **Multiple imputation.**
   - `mice`, with m = 5 and 10 iterations.
   - Predictive mean matching for numeric variables and polytomous regression for categorical ones.
   - Imputation quality was checked with density overlays, summary statistics, category proportions, and a regression pooled by Rubin's rules.
5. **Modelling (`tidymodels`).**
   - A stratified 75/25 split, with 5-fold stratified CV.
   - Four model types, each tuned over a 15-point Latin hypercube grid: random forest, XGBoost, elastic net and k-nearest neighbours.
   - A `stacks` meta-learner (regularised linear blend) combined them.
6. **Interpretation.** XGBoost gain importance, `DALEX` permutation importance and partial dependence profiles. A Kruskal–Wallis test compared popularity across speechiness categories.

| Model | Test RMSE | Test R² | Test MAE |
|---|---|---|---|
| Stacked ensemble | 19.03 | 0.201 | 14.9 |
| Random forest | 19.12 | 0.200 | 15.0 |
| XGBoost | 19.59 | 0.154 | 15.4 |
| KNN | 20.65 | 0.065 | 16.2 |
| Elastic net | 20.95 | 0.031 | 16.7 |

<p float="left">
  <img src="results/figures/Q3_Fig11_Permutation_Importance.png" width="49%" />
  <img src="results/figures/Q2b_Fig4_Missingness_Relationship.png" width="49%" />
</p>

## Limitations and known issues

- **Imputation before the split (a mild leakage risk).** MICE was fitted on the full dataset, including the outcome and the rows later used for testing. The test metrics may therefore be slightly optimistic. A stricter design would fit the imputation inside the resampling, or on the training rows only.
- **Only the first imputed dataset was used for modelling.** The model does not carry imputation uncertainty, although the pooled regression in step 4 does.
- **Hard-coded interpretation lines.** Some of the printed interpretation text (for example the correlation values) is fixed and describes the original run.
- **Low explanatory power.** An R² of about 0.20 means audio features alone are weak predictors of popularity. Artist, release date and marketing are not in the data.

## Reproducing

1. Place the dataset at `data/song_data.csv` (see [`data/README.md`](data/README.md)).
2. Install the packages listed at the top of `R/song_popularity_analysis.R`.
3. From the project root, run `source("R/song_popularity_analysis.R")`. Figures and tables are written to `results/run_output/`.

**Verification status.** The code has been reviewed but not re-run for this portfolio version. The figures and numbers above come from the original coursework run, which used a module-issued seed. With the default `SEED`, the 70% subsample and the results will differ slightly. `grid_latin_hypercube()` is deprecated in recent versions of `dials`, and may warn.

## Tools

R, tidyverse, tidymodels (recipes, tune, workflows), stacks, ranger, xgboost, glmnet, kknn, mice, naniar, VIM, DALEX, patchwork.

## Data

The analysis uses a Spotify song audio-features dataset supplied by the module, with deliberately introduced data-quality problems. It is not redistributed here.

**Author:** Dharani Sree Gandra, MSc Statistics and Data Science, University of Strathclyde.
