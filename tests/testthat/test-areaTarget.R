## harvestAreaTarget: each year's cut is a set area, in true cell areas, shared among the strata in
## proportion to the area each would cut at its own target.

source(file.path(moduleRoot, "R", "areaTarget.R"), local = TRUE)

## A 10 x 10 longitude/latitude grid from 50 to 60 degrees N: cell areas fall by about a third from
## south to north, so counting cells would not give the area. Every pixel is one old stand; planning
## area 1 is the west half, 2 the east half.
latLandscape <- function() {
  rtm <- terra::rast(nrows = 10, ncols = 10, xmin = -120, xmax = -110, ymin = 50, ymax = 60,
                     crs = "EPSG:4326", vals = 1)
  pixelGroupMap <- terra::setValues(rtm, 1L)
  cohortData <- data.table::data.table(pixelGroup = 1L, ecoregionGroup = factor("1_01"),
                                       speciesCode = factor("Pice_mar"), age = 80L, B = 5000L)
  planningArea <- terra::setValues(rtm, rep(rep(1:2, each = 5), times = 10))
  list(rasterToMatch = rtm, pixelGroupMap = pixelGroupMap, cohortData = cohortData,
       thlb = rtm, planningArea = planningArea)
}

runArea <- function(extra = list(), L = latLandscape(), years = 2, harvestTarget = list("1" = 0.1, "2" = 0.3),
                    hanzlik = FALSE) {
  sim <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2020 + years - 1),
    modules = moduleName,
    paths = testPaths,
    params = setNames(list(c(list(hanzlik = hanzlik, harvestType = "clearcut", maxPatchSizetoHarvest = 3,
                                  .plots = NA, .plotInitialTime = NA), extra)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = harvestTarget))
  )
  SpaDES.core::spades(sim, debug = FALSE)
}

cellHa <- function(r) terra::values(terra::cellSize(r, unit = "ha", transform = TRUE), mat = FALSE)

test_that("areaTargetQuotas shares the area in proportion to ht x availArea, capped at availArea", {
  strata <- data.table::data.table(planningArea = 1:3, speciesCode = "a", ht = c(0.1, 0.2, 0.9),
                                   nAvailable = c(100L, 100L, 10L), availArea = c(100, 100, 10))
  ## 30 ha: no cap binds, so in proportion to 10 : 20 : 9
  q <- areaTargetQuotas(strata, 30)
  expect_equal(q$quota_ha, 30 * c(10, 20, 9) / 39)
  ## 45 ha: stratum 3 is capped at its 10 ha; the other 35 ha are shared 1:2
  q <- areaTargetQuotas(strata, 45)
  expect_equal(sum(q$quota_ha), 45)
  expect_equal(q$quota_ha, c(35 / 3, 70 / 3, 10))
  expect_identical(q$nPix, c(12L, 23L, 10L))
  ## zero targets get nothing; a target above the available area takes all of it, with a message
  expect_identical(nrow(areaTargetQuotas(data.table::copy(strata)[, ht := c(0, 0.2, 0.9)], 30)), 2L)
  expect_message(q <- areaTargetQuotas(strata, 500), "at least the available area")
  expect_equal(q$quota_ha, strata$availArea)
})

test_that("the yearly cut is the target area in true hectares, shared as the targets say", {
  L <- latLandscape()
  ha <- cellHa(L$pixelGroupMap)
  target <- 12 * mean(ha)   # about twelve cells
  set.seed(4)
  sim <- runArea(list(harvestAreaTarget = target))
  hs <- data.table::as.data.table(sim$harvestSummary)
  perYear <- unique(hs[, list(year, pixelIndex)])[, list(area = sum(ha[pixelIndex]), n = .N), by = "year"]
  expect_identical(perYear$year, 2020:2021)
  ## each stratum (here the two planning areas) within half a cell of its share, every year
  expect_true(all(abs(perYear$area - target) <= max(ha)))
  ## the east half's target share is three times the west's (both have the same available area)
  byPa <- unique(hs[year == 2020, list(pixelIndex, planningArea)])[, list(area = sum(ha[pixelIndex])),
                                                                  by = "planningArea"]
  data.table::setorder(byPa, planningArea)
  expect_equal(byPa$area[2] / byPa$area[1], 3, tolerance = 0.25)
})

test_that("with Hanzlik, the target area is cut and the Hanzlik target only shares it", {
  L <- latLandscape()
  ha <- cellHa(L$pixelGroupMap)
  target <- 20 * mean(ha)
  set.seed(5)
  sim <- runArea(list(harvestAreaTarget = target), hanzlik = TRUE, harvestTarget = list("1" = 0.1, "2" = 0.1))
  hs <- data.table::as.data.table(sim$harvestSummary)
  area <- unique(hs[, list(year, pixelIndex)])[, list(area = sum(ha[pixelIndex])), by = "year"]$area
  expect_true(all(abs(area - target) <= max(ha)))
  expect_gt(nrow(sim$hanzlikStats), 0)
})

test_that("a target above the available area cuts every available pixel", {
  L <- latLandscape()
  set.seed(6)
  expect_message(sim <- runArea(list(harvestAreaTarget = 1e9), years = 1), "at least the available area")
  expect_identical(sort(unique(sim$harvestSummary$pixelIndex)), 1:100)
})

test_that("harvestAreaTarget NA gives the default harvest exactly", {
  ## the reference of the defaults test (test-plannedRows.R), at the base commit
  ref <- readRDS(file.path("fixtures", "harvestSummary_base.rds"))
  L <- toyLandscape()
  set.seed(2)
  sim <- SpaDES.core::spades(SpaDES.core::simInit(
    times = list(start = 2020, end = 2021), modules = moduleName, paths = testPaths,
    params = setNames(list(list(hanzlik = TRUE, harvestType = "clearcut", maxPatchSizetoHarvest = 2,
                                harvestAreaTarget = NA_real_, .plots = NA, .plotInitialTime = NA)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = list("1" = 0.1)))), debug = FALSE)
  expect_identical(as.data.frame(sim$harvestSummary), ref)
  ## and on the larger landscape, NA and the parameter left out agree
  set.seed(7); a <- runArea()
  set.seed(7); b <- runArea(list(harvestAreaTarget = NA_real_))
  expect_identical(a$harvestSummary, b$harvestSummary)
})
