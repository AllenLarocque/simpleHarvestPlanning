## standInventory read through `useStandInventory`: stand age and leading species come from the
## inventory instead of cohortData.

## An inventory built with the module's own rule: B-weighted age per pixelGroup, leading species
## the species of the largest single cohort. One row per forested pixel.
inventoryFromCohorts <- function(L, year) {
  cd <- data.table::as.data.table(L$cohortData)
  stands <- cd[, list(age = sum(B * age) / sum(B),
                      leadingSpecies = as.character(speciesCode[B == max(B)]),
                      nMax = sum(B == max(B))), by = "pixelGroup"]
  pg <- terra::values(L$pixelGroupMap)[, 1]
  inv <- data.table::data.table(pixelIndex = which(!is.na(pg)), pixelGroup = pg[!is.na(pg)])
  inv <- stands[inv, on = "pixelGroup"]
  data.table::setorder(inv, pixelIndex)
  inv[, list(pixelIndex = as.integer(pixelIndex), standID = as.integer(pixelGroup),
             year = as.integer(year), age = as.numeric(age), leadingSpecies,
             stratum = NA_character_, curveID = NA_character_, volume = NA_real_, nMax)]
}

runInventory <- function(params = list(), objects = list(), harvestTarget = list("1" = 0.5)) {
  L <- toyLandscape()
  set.seed(3)
  sim <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2020),
    modules = moduleName,
    paths = testPaths,
    params = setNames(list(modifyList(list(hanzlik = TRUE, harvestType = "partial",
                                           maxPatchSizetoHarvest = 2, .plots = NA,
                                           .plotInitialTime = NA), params)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = harvestTarget), objects)
  )
  SpaDES.core::spades(sim, debug = FALSE)
}

test_that("an inventory built with the module's own rule gives the default harvest", {
  L <- toyLandscape()
  inv <- inventoryFromCohorts(L, 2020)
  ## no tied largest cohorts, so the default path's random tie-break is not used
  expect_true(all(inv$nMax == 1L))
  inv[, nMax := NULL]
  ref <- runInventory()
  sim <- runInventory(list(useStandInventory = TRUE), list(standInventory = inv))
  expect_gt(nrow(ref$harvestSummary), 0)
  expect_identical(sim$harvestSummary, ref$harvestSummary)
  expect_identical(terra::values(sim$rstCurrentHarvest), terra::values(ref$rstCurrentHarvest))
})

test_that("an inventory is ignored unless useStandInventory is TRUE", {
  L <- toyLandscape()
  inv <- inventoryFromCohorts(L, 2020)[, nMax := NULL]
  inv[, age := 0]  # would cut nothing if it were read
  ref <- runInventory()
  sim <- runInventory(objects = list(standInventory = inv))
  expect_identical(sim$harvestSummary, ref$harvestSummary)
})

test_that("an inventory for another year stops", {
  L <- toyLandscape()
  inv <- inventoryFromCohorts(L, 2019)[, nMax := NULL]
  expect_error(runInventory(list(useStandInventory = TRUE), list(standInventory = inv)),
               "standInventory.*year.*2019.*2020")
})

test_that("useStandInventory needs a standInventory", {
  expect_error(runInventory(list(useStandInventory = TRUE)), "standInventory")
})

test_that("pixels with NA age are never harvested", {
  L <- toyLandscape()
  inv <- inventoryFromCohorts(L, 2020)[, nMax := NULL]
  inv[pixelIndex %in% 1:4, age := NA_real_]
  ## no Hanzlik and a target of 1: every eligible pixel is wanted, so pixels 1-4 would be cut
  ## if they were eligible
  sim <- runInventory(list(useStandInventory = TRUE, hanzlik = FALSE),
                      list(standInventory = inv), harvestTarget = list("1" = 1))
  expect_gt(nrow(sim$harvestSummary), 0)
  expect_false(any(sim$harvestSummary$pixelIndex %in% 1:4))
  ref <- runInventory(list(hanzlik = FALSE), harvestTarget = list("1" = 1))
  expect_true(any(ref$harvestSummary$pixelIndex %in% 1:4))
})

test_that("an inventory without a required column stops, naming it", {
  L <- toyLandscape()
  inv <- inventoryFromCohorts(L, 2020)[, nMax := NULL]
  expect_error(runInventory(list(useStandInventory = TRUE),
                            list(standInventory = data.table::copy(inv)[, year := NULL])),
               "standInventory is missing column.*year")
  expect_error(runInventory(list(useStandInventory = TRUE),
                            list(standInventory = data.table::copy(inv)[, leadingSpecies := NULL])),
               "standInventory is missing column.*leadingSpecies")
})

test_that("an empty standInventory (columns present, zero rows) harvests nothing that year", {
  L <- toyLandscape()
  inv <- inventoryFromCohorts(L, 2020)[, nMax := NULL][0]
  for (hz in c(TRUE, FALSE)) {
    sim <- runInventory(list(useStandInventory = TRUE, hanzlik = hz),
                        list(standInventory = inv), harvestTarget = list("1" = 1))
    expect_identical(nrow(sim$harvestSummary), 0L, info = hz)
    expect_identical(sum(terra::values(sim$rstCurrentHarvest), na.rm = TRUE), 0, info = hz)
  }
  ## a non-empty inventory for another year still stops
  inv2 <- inventoryFromCohorts(L, 2019)[, nMax := NULL]
  expect_error(runInventory(list(useStandInventory = TRUE), list(standInventory = inv2)),
               "year.*2019.*2020")
})
