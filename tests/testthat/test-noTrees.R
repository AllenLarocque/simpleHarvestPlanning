## A study area with no tree species (e.g. fireSense zones 3.2.1, 3.2.4, 3.2.5 and 3.3.2):
## Biomass_borealDataPrep then makes an empty cohortData and a pixelGroupMap of 0.

noTreesLandscape <- function() {
  L <- toyLandscape()
  L$cohortData <- data.table::data.table(pixelGroup = integer(0), ecoregionGroup = factor(), speciesCode = factor(),
                                         age = integer(0), B = integer(0), totalBiomass = integer(0))
  L$pixelGroupMap <- terra::setValues(L$rasterToMatch, 0L)
  L
}

test_that("no trees: runs, cuts nothing, and the harvest maps are 0", {
  settings <- list(list(harvestType = "clearcut"), list(harvestType = "partial"),
                   list(harvestType = "clearcut", hanzlik = TRUE, rotationAge = 100),
                   list(harvestType = "clearcut", harvestAreaTarget = 50),
                   list(harvestType = "clearcut", writeDisturbanceTable = TRUE))
  for (params in settings) {
    sim <- SpaDES.core::simInit(times = list(start = 2020, end = 2022), modules = moduleName, paths = testPaths,
                                params = setNames(list(c(list(.plots = NA, .plotInitialTime = NA), params)), moduleName),
                                objects = noTreesLandscape())
    sim <- SpaDES.core::spades(sim, debug = FALSE)
    info <- paste(names(params), params, collapse = ", ")
    expect_identical(nrow(sim$harvestSummary), 0L, info = info)
    expect_true(all(terra::values(sim$rstCurrentHarvest)[, 1] %in% 0), info = info)
    expect_true(all(terra::values(sim$cumulativeHarvestMap)[, 1] %in% 0), info = info)
    expect_length(sim$speciesHarvestMaps, 0L)
    expect_identical(NROW(sim$disturbanceTable), 0L, info = info)
  }
})

test_that("no trees: the plots and the end-of-run summary do not stop the run", {
  sim <- SpaDES.core::simInit(times = list(start = 2020, end = 2021), modules = moduleName, paths = testPaths,
                              params = setNames(list(list(.plots = "png", hanzlik = TRUE, rotationAge = 100)), moduleName),
                              objects = noTreesLandscape())
  expect_no_error(SpaDES.core::spades(sim, debug = FALSE))
})

test_that("trees but no land base: runs and cuts nothing", {
  L <- toyLandscape()
  L$thlb[] <- NA
  for (hanzlik in c(TRUE, FALSE)) {
    sim <- SpaDES.core::simInit(times = list(start = 2020, end = 2021), modules = moduleName, paths = testPaths,
                                params = setNames(list(list(.plots = "png", hanzlik = hanzlik)), moduleName), objects = L)
    sim <- SpaDES.core::spades(sim, debug = FALSE)
    expect_identical(nrow(sim$harvestSummary), 0L)
  }
})
