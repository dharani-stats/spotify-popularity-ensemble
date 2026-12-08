# Install the packages used by R/run_analysis.R and the tests.
# Versions used for the reported run (R 4.6.2): tidyverse 2.0.0, tidymodels 1.5.0,
# stacks 1.1.1, mice 3.20.0, ranger 0.18.0, xgboost 3.2.1.1, glmnet 5.2, kknn 1.4.1,
# DALEX 2.5.4, DALEXtra 2.3.1, patchwork 1.3.2, future 1.83.0, testthat 3.3.2.
pkgs <- c("tidyverse", "tidymodels", "stacks", "mice", "ranger", "xgboost", "glmnet",
          "kknn", "DALEX", "DALEXtra", "patchwork", "future", "testthat")
install.packages(setdiff(pkgs, rownames(installed.packages())))
