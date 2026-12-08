# Song Popularity Prediction: Finding and Fixing Leakage in a Stacked Ensemble

This project predicts Spotify song popularity (0–100) from audio features with a tuned stacked ensemble in R. Its main lesson is about **validation**:

- The design I submitted as MSc coursework let information from the test set leak into training.
- The corrected pipeline shows that the true predictive skill is lower.
- The repository keeps both versions so that the difference can be measured.

![Test RMSE by design](results/figures/test_rmse_by_design.png)

## Key findings (post-assessment re-analysis, same data and seed for both designs)

| | Original coursework design | **Corrected design** |
|---|---|---|
| Imputation | MICE fitted on **all** rows, including the outcome and the future test rows, **before** the split | Median/mode imputation re-estimated **inside each resample**, from training data only |
| Split and CV | Random 75/25 split; random 5-fold CV | Split and CV **grouped by song name** |
| Test rows whose song also appears in training | **1,432 of 4,323 (33%)** | **0 of 4,320** |
| Stacked ensemble: test RMSE / R² | 18.66 / 0.223 | **19.82 / 0.130** |
| Random forest alone: test RMSE / R² | 18.77 / 0.221 | 19.93 / 0.126 |
| Linear regression baseline: RMSE / R² | 20.78 / 0.037 | 20.95 / 0.029 |
| Predict the training mean: RMSE | 21.18 | 21.25 |

- **Most of the original design's advantage was leakage.** The dataset has 17,288 distinct rows but only 13,070 distinct song names. Under a random split, a third of the test songs had a copy in the training data. Grouping by song name removes this, and test R² falls from 0.22 to 0.13.
- **The models still beat simple baselines after correction.** The ensemble cuts RMSE by 6.8% against predicting the mean and by 5.4% against linear regression. Audio features alone explain little of a song's popularity.
- **The ensemble adds almost nothing over a tuned random forest** (19.82 against 19.93).

> **Earlier numbers retired.** The original coursework reported test RMSE 19.03 and R² 0.201 on a personalised 70% subsample. Those figures came from the leaky design, so they are no longer quoted as the project's result.

## Missing data

- **Missingness is informative.** In the training data, songs with missing Energy have a mean popularity of 31.6, against 53.2 when Energy is observed (Welch t = 23.5, p < 10⁻¹⁰⁰). MCAR is therefore rejected.
- **Why Energy tops the importance ranking.** Energy is the most important predictor by permutation importance, but much of that importance is a missingness effect. Missing values are imputed with the training median (0.672), so the model learns a sharp dip in predicted popularity at exactly that value. The dip is visible in the partial dependence plot below. An explicit missingness indicator (`step_indicate_na`) would make this effect transparent, and is the natural next step.
- **Inference.** For inference, as distinct from prediction, MICE (m = 5) and Rubin's rules are still used, now fitted on the training data only. They are saved in `results/tables/pooled_regression_training.csv`.

<p float="left">
  <img src="results/figures/permutation_importance.png" width="49%" />
  <img src="results/figures/partial_dependence.png" width="49%" />
</p>

## Methods

1. **Cleaning** (row-wise rules only, so they are safe before splitting):
   - 1,547 exact duplicates removed;
   - impossible values set to missing: durations under 10 s or over 15 min, Acousticness outside [0, 1], negative tempo, and a time signature of 0.

   Every count is logged in `results/tables/cleaning_log.csv`.
2. **Split.** 75/25, grouped by `song_name`. Hyperparameters are tuned with grouped 5-fold CV on the training set only.
3. **Preprocessing** (a `recipes` recipe re-estimated in every resample): imputation, one-hot encoding, removal of zero-variance features, standardisation, and a correlation filter at 0.95.
4. **Models** (as in the coursework):
   - random forest (500 trees)
   - XGBoost (500 trees)
   - elastic net
   - k-NN

   Each is tuned over a 10-point Latin-hypercube space-filling grid (`grid_space_filling`, which replaces the deprecated `grid_latin_hypercube`). The models are combined by a `stacks` regularised linear blend.
5. **Baselines.** The training mean, and ordinary linear regression.
6. **Interpretation.** `DALEX` permutation importance (10 permutations) and partial dependence for the four most important numeric predictors, both on the test set.

Every number printed by the script is computed from the data. The coursework script printed some interpretation text with fixed numbers; the new script writes it programmatically to `results/results_summary.md`.

## What changed from the coursework

| Item | Coursework (`original/`) | This version |
|---|---|---|
| Data used | A personalised random 70% subsample (module requirement) | All 17,288 cleaned rows |
| Imputation | MICE on all rows before splitting; first imputed dataset used for modelling | In-fold median/mode for prediction; MICE on training data for inference |
| Train–test separation | Random | Grouped by song |
| Baselines | None | Mean and linear regression |
| Grid function | `grid_latin_hypercube` (deprecated) | `grid_space_filling` |
| Tests | None | 14 `testthat` checks on the cleaning and metric functions, run by GitHub Actions |

## Limitations

- **Song names are an imperfect identifier.** Different songs can share a title, so grouping by name is conservative, and some near-duplicates may have slightly different titles.
- **Simple imputation.** Median/mode imputation for prediction is simple. Bagged-tree imputation or missingness indicators may help, but they were not tested here because of computing time.
- **Smaller grid than the coursework.** The grid is 10 points per model, against 15 in the coursework, to fit the run into about 45 minutes on a 2-core machine.
- **Missing predictors.** Popularity depends heavily on artist, release date and marketing, none of which are in the data.

## Repository structure

```text
spotify-popularity-ensemble/
├── README.md
├── R/functions.R                 cleaning, metrics and reporting helpers
├── R/run_analysis.R              full analysis: both designs, baselines, stacking, interpretation, figures
├── tests/testthat/               unit tests for R/functions.R
├── results/                      tables, figures, generated summary and session info from the reported run
├── original/                     the coursework script (paths and personal seed changed) and its figures
├── data/README.md                data requirements (data not included)
└── .github/workflows/tests.yml   runs the unit tests on every push
```

## Reproducing

1. Place the dataset at `data/song_data.csv` (see [`data/README.md`](data/README.md)).
2. Install the R packages: tidyverse, tidymodels, stacks, mice, ranger, xgboost, glmnet, kknn, DALEX, DALEXtra, patchwork, testthat.
3. From the project root, run `Rscript R/run_analysis.R`. The run takes about 45 minutes on 2 cores; set `GRID_SIZE=2` for a quick smoke test.
4. Run the tests with `Rscript -e 'testthat::test_dir("tests/testthat")'`.

**Execution status (8 Dec 2026).** The full analysis ran end-to-end in R 4.6.2 (`results/session_info.txt`), and every number above comes from that run. All 14 unit tests pass.

## Data

The analysis uses a Spotify audio-features dataset supplied by the module. It appears to be derived from a public Kaggle song dataset, with data-quality problems deliberately introduced for teaching. It is not redistributed here.

**Author:** Dharani Sree Gandra, MSc Statistics and Data Science, University of Strathclyde. The original analysis was MSc Statistical Machine Learning coursework (2025/26); the leakage correction was carried out after assessment.
