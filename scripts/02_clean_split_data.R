# 02_clean_split_data.R
# Read the original Kaggle CSV, validate the raw data, select the 11 order-time
# predictors and target, and reproducibly split it into 80% training and 20%
# held-out test observations.
#
# Example (from repository root):
# Rscript scripts/02_clean_split_data.R \
#   --input=data/raw/global_food_delivery_enriched_market_2026.csv \
#   --train_output=data/processed/orders_train.csv \
#   --test_output=data/processed/orders_test.csv --seed=522

"Usage:
  02_clean_split_data.R --input=<file> --train_output=<file> --test_output=<file> [--seed=<n>]

Options:
  --input=<file>         Path to original raw dataset CSV.
  --train_output=<file>  Path at which to write training CSV.
  --test_output=<file>   Path at which to write test CSV.
  --seed=<n>             Random seed for sampling [default: 522].
" -> doc

args <- docopt::docopt(doc)

suppressPackageStartupMessages(library(tidyverse))
suppressPackageStartupMessages(library(pointblank))

seed <- suppressWarnings(as.integer(args$seed))
if (is.na(seed)) stop("--seed must be an integer.")
if (!file.exists(args$input)) stop("Input CSV not found: ", args$input)

# Checklist 1: Correct data file format
if (!stringr::str_ends(args$input, "\\.csv$")) {
  stop("Input file must be a .csv file: ", args$input)
}
if (normalizePath(args$train_output, mustWork = FALSE) == normalizePath(args$test_output, mustWork = FALSE)) {
  stop("Training and test output paths must be different.")
}

orders <- readr::read_csv(args$input, show_col_types = FALSE)

columns <- c(
  "metro_city", "cuisine_category", "order_channel", "order_value_usd",
  "discount_applied_usd", "delivery_distance_km", "estimated_prep_time_min",
  "delivery_fee_usd", "restaurant_price_tier", "is_peak_hour",
  "weather_condition", "estimated_restaurant_net_margin_usd"
)

# Pre-split validation checks (stops with an error on failure by default in R)
orders |>
  # Checklist 2: Correct column names
  pointblank::col_exists(columns = dplyr::all_of(columns)) |>
  # Checklist 3: Correct column types across all 12 used columns
  pointblank::col_schema_match(
    schema = pointblank::col_schema(
      metro_city = "character",
      cuisine_category = "character",
      order_channel = "character",
      order_value_usd = "numeric",
      discount_applied_usd = "numeric",
      delivery_distance_km = "numeric",
      estimated_prep_time_min = "numeric",
      delivery_fee_usd = "numeric",
      restaurant_price_tier = "character",
      is_peak_hour = "logical",
      weather_condition = "character",
      estimated_restaurant_net_margin_usd = "numeric"
    ),
    complete = FALSE,
    in_order = FALSE
  ) |>
  # Checklist 4: No missing values in any used column
  pointblank::col_vals_not_null(columns = dplyr::all_of(columns)) |>
  # Checklist 5: No completely empty rows
  pointblank::specially(fn = function(x) !any(rowSums(is.na(x)) == ncol(x))) |>
  # Checklist 6: No duplicate rows
  pointblank::rows_distinct() |>
  # Checklist 7: Value ranges / no out-of-range outliers for numeric predictors
  pointblank::col_vals_between(
    columns = c(
      order_value_usd, discount_applied_usd, delivery_distance_km,
      estimated_prep_time_min, delivery_fee_usd
    ),
    left = 0, right = 10000
  ) |>
  # Checklist 8: Valid category levels for logical and categorical columns
  pointblank::col_vals_in_set(columns = is_peak_hour, set = c(TRUE, FALSE)) |>
  pointblank::col_vals_in_set(
    columns = c(
      metro_city, cuisine_category, order_channel,
      restaurant_price_tier, weather_condition
    ),
    set = unique(unlist(orders[c(
      "metro_city", "cuisine_category", "order_channel",
      "restaurant_price_tier", "weather_condition"
    )]))
  ) |>
  # Checklist 9: Expected target variable distribution (range & mean check)
  pointblank::col_vals_between(
    columns = estimated_restaurant_net_margin_usd,
    left = -500, right = 5000
  ) |>
  pointblank::specially(
    fn = function(df) {
      target_mean <- mean(df$estimated_restaurant_net_margin_usd, na.rm = TRUE)
      target_mean > -100 && target_mean < 1000
    }
  )

if (nrow(orders) < 2) stop("At least two observations are required.")

# Reproducible 80/20 train/test split
set.seed(seed)
train_rows <- sample(seq_len(nrow(orders)), size = floor(0.8 * nrow(orders)))
orders_train <- orders |>
  dplyr::slice(train_rows) |>
  dplyr::select(dplyr::all_of(columns))
orders_test <- orders |>
  dplyr::slice(-train_rows) |>
  dplyr::select(dplyr::all_of(columns))

# Post-split correlation checks (TRAINING DATA ONLY - prevents data leakage)
orders_train |>
  # Checklist 10: Feature-target correlations (check no suspiciously leaky target proxy >= 0.95)
  pointblank::specially(
    fn = function(df) {
      num_predictors <- df |>
        dplyr::select(where(is.numeric), -estimated_restaurant_net_margin_usd)
      target_cors <- stats::cor(num_predictors, df$estimated_restaurant_net_margin_usd, use = "complete.obs")
      max(abs(target_cors)) < 0.95
    },
    actions = pointblank::warn_on_fail()
  ) |>
  # Checklist 11: Feature-feature correlations (check multicollinearity < 0.95)
  pointblank::specially(
    fn = function(df) {
      num_predictors <- df |>
        dplyr::select(where(is.numeric), -estimated_restaurant_net_margin_usd)
      cor_mat <- stats::cor(num_predictors, use = "complete.obs")
      diag(cor_mat) <- 0
      max(abs(cor_mat)) < 0.95
    },
    actions = pointblank::warn_on_fail()
  )

dir.create(dirname(args$train_output), recursive = TRUE, showWarnings = FALSE)
dir.create(dirname(args$test_output), recursive = TRUE, showWarnings = FALSE)
readr::write_csv(orders_train, args$train_output)
readr::write_csv(orders_test, args$test_output)

message("Training: ", nrow(orders_train), " rows, ", ncol(orders_train),
        " columns -> ", args$train_output)
message("Test: ", nrow(orders_test), " rows, ", ncol(orders_test),
        " columns -> ", args$test_output)