## Planned rows for the shared disturbanceTable, and the harvest event priority.
## Uses runToy() style set-up from test-module.R, with extra parameters.

runPlanned <- function(extra = list(), years = 2, harvestTarget = list("1" = 0.1)) {
  L <- toyLandscape()
  sim <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2020 + years - 1),
    modules = moduleName,
    paths = testPaths,
    params = setNames(list(c(list(hanzlik = TRUE, harvestType = "clearcut", maxPatchSizetoHarvest = 2,
                                  .plots = NA, .plotInitialTime = NA), extra)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = harvestTarget))
  )
  SpaDES.core::spades(sim, debug = FALSE)
}

harvestPriorities <- function(sim) {
  cd <- as.data.frame(SpaDES.core::completed(sim))
  unique(cd$eventPriority[cd$eventType == "harvest"])
}

existingTable <- function(source = "other", type = "partial") {
  data.table::data.table(
    year = 1L, pixelIndex = 1L, speciesCode = "x", ageMin = 1L, ageMax = 1L, severity = 1,
    severityBasis = "biomass", type = type, source = source, stage = "planned",
    prescription = NA_character_)
}

test_that("defaults unchanged: priority 5, harvestSummary as at the base commit, table untouched", {
  ## 5 is SpaDES.core's default event priority, `.normal()`
  expect_identical(SpaDES.core::.normal(), 5)
  set.seed(2)
  sim <- runPlanned()
  expect_identical(harvestPriorities(sim), 5)
  expect_null(sim$disturbanceTable)
  ## reference made from the base commit (before these parameters); see
  ## fixtures/make_harvestSummary_base.R
  ref <- readRDS(file.path("fixtures", "harvestSummary_base.rds"))
  expect_gt(nrow(ref), 0)
  expect_identical(as.data.frame(sim$harvestSummary), ref)

  ## explicit defaults give the same
  set.seed(2)
  simExplicit <- runPlanned(list(harvestPriority = 5, writeDisturbanceTable = FALSE,
                                 harvestPrescription = NA_character_))
  expect_identical(as.data.frame(simExplicit$harvestSummary), ref)

  ## a table supplied by another module is left exactly as it was
  L <- toyLandscape()
  existing <- existingTable()
  before <- data.table::copy(existing)
  simInitd <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2021), modules = moduleName, paths = testPaths,
    params = setNames(list(list(hanzlik = TRUE, harvestType = "clearcut", maxPatchSizetoHarvest = 2,
                                .plots = NA, .plotInitialTime = NA)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = list("1" = 0.1), disturbanceTable = existing)))
  set.seed(2)
  simInitd <- SpaDES.core::spades(simInitd, debug = FALSE)
  expect_gt(nrow(simInitd$harvestSummary), 0)
  expect_identical(simInitd$disturbanceTable, before)
})

test_that("harvestPriority is used", {
  set.seed(2)
  sim <- runPlanned(list(harvestPriority = 2.5))
  expect_identical(harvestPriorities(sim), 2.5)
})

test_that("planned rows match harvestSummary", {
  skip_if_not_installed("disturbanceTable")
  set.seed(2)
  sim <- runPlanned(list(writeDisturbanceTable = TRUE, harvestPrescription = "toyRx"))
  dt <- sim$disturbanceTable
  hs <- sim$harvestSummary
  expect_gt(nrow(hs), 0)
  expect_identical(nrow(dt), nrow(hs))
  expect_identical(names(dt), names(disturbanceTable::disturbanceTableColumns("planned")))
  expect_no_error(disturbanceTable::validateDisturbanceTable(dt, "planned"))
  for (yr in unique(hs$year)) {
    a <- dt[year == yr, .(pixelIndex, speciesCode, ageMin)]
    b <- hs[year == yr, .(pixelIndex, speciesCode = as.character(speciesCode), ageMin = age)]
    data.table::setorder(a, pixelIndex, speciesCode)
    data.table::setorder(b, pixelIndex, speciesCode)
    expect_equal(a, b, ignore_attr = TRUE)
  }
  expect_identical(dt$ageMin, dt$ageMax)
  expect_true(all(dt$severity == 1))
  expect_true(all(dt$severityBasis == "biomass"))
  expect_true(all(dt$type == "clearcut"))
  expect_true(all(dt$source == "simpleHarvestPlanning"))
  expect_true(all(dt$stage == "planned"))
  expect_true(all(dt$prescription == "toyRx"))
})

test_that("planned rows are appended to an existing disturbanceTable", {
  skip_if_not_installed("disturbanceTable")
  L <- toyLandscape()
  existing <- existingTable()
  sim <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2020), modules = moduleName, paths = testPaths,
    params = setNames(list(list(hanzlik = TRUE, harvestType = "partial", maxPatchSizetoHarvest = 2,
                                .plots = NA, .plotInitialTime = NA,
                                writeDisturbanceTable = TRUE)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = list("1" = 0.1), disturbanceTable = existing)))
  set.seed(2)
  sim <- SpaDES.core::spades(sim, debug = FALSE)
  dt <- sim$disturbanceTable
  expect_gt(nrow(dt), 1L)
  expect_identical(dt$source[1], "other")
  expect_no_error(disturbanceTable::validateDisturbanceTable(dt, "planned"))
  newRows <- dt[-1]
  expect_true(all(newRows$source == "simpleHarvestPlanning"))
  expect_true(all(newRows$type == "partial"))
  expect_true(all(is.na(newRows$prescription)))
})

test_that("harvestPrescription must be a single string", {
  expect_error(runPlanned(list(writeDisturbanceTable = TRUE, harvestPrescription = c("a", "b")),
                          years = 1), "harvestPrescription must be")
})
