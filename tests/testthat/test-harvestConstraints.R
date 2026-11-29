## harvestConstraints (zones + rules) read through `useHarvestConstraints`, converted to the
## spatialConstraints format by rotationLayersFromConstraints().

## The module's R/ helpers are plain functions; source them if the tests run without the
## module's package rendition.
if (!exists("rotationLayersFromConstraints", mode = "function"))
  source(file.path(moduleRoot, "R", "harvestConstraints.R"), local = TRUE)

zoneLayer <- function(template, cells) {
  z <- terra::rast(template)
  z[] <- NA_real_
  z[cells] <- 1
  z
}

ruleRow <- function(ruleID, zoneLayer, type, minAge = NA_real_, maxShare = NA_real_,
                    belowAge = NA_real_) {
  data.table::data.table(ruleID = ruleID, zoneLayer = zoneLayer, type = type,
                         category = "test", minAge = minAge, maxShare = maxShare,
                         belowAge = belowAge, source = "test")
}

## zone A: noHarvest on 1-4; zone B: minAge 80 on 3-8;
## zone C: maxShareBelowAge (0.25, 30) and minAge 60 on 7-10
threeZones <- function(template) {
  zones <- c(zoneLayer(template, 1:4), zoneLayer(template, 3:8), zoneLayer(template, 7:10))
  names(zones) <- c("A", "B", "C")
  rules <- rbind(ruleRow("a1", "A", "noHarvest"),
                 ruleRow("b1", "B", "minAge", minAge = 80),
                 ruleRow("c1", "C", "maxShareBelowAge", maxShare = 0.25, belowAge = 30),
                 ruleRow("c2", "C", "minAge", minAge = 60))
  list(zones = zones, rules = rules)
}

expectedRotation <- c(rep(NA, 4), rep(80, 2), rep(120, 4), rep(100, 6))

test_that("rotationLayersFromConstraints: noHarvest wins, then each zone's longest rotation", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  layers <- rotationLayersFromConstraints(hc, L$rasterToMatch)
  expect_s4_class(layers, "SpatRaster")
  expect_identical(names(layers), c("A", "B", "C"))
  ## spatialConstraints format: rotation inside the zone, 0 outside, NA = no harvest
  expect_identical(terra::values(layers[["C"]])[, 1], c(rep(0, 6), rep(120, 4), rep(0, 6)))
  rot <- terra::values(timberSupply::rotationAgeMap(layers, L$rasterToMatch, 100))[, 1]
  expect_identical(rot, expectedRotation)
})

test_that("zero rules give NULL", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  expect_null(rotationLayersFromConstraints(list(zones = NULL, rules = hc$rules[0]),
                                            L$rasterToMatch))
})

test_that("an unsupported rule type stops, or with skipUnsupported is dropped with a warning", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  hc$zones <- c(hc$zones, setNames(zoneLayer(L$rasterToMatch, 11:16), "D"))
  hc$rules <- rbind(hc$rules, ruleRow("d1", "D", "earlySeralWithin"), fill = TRUE)
  expect_error(rotationLayersFromConstraints(hc, L$rasterToMatch), "earlySeralWithin.*d1")
  expect_warning(layers <- rotationLayersFromConstraints(hc, L$rasterToMatch,
                                                         skipUnsupported = TRUE),
                 "earlySeralWithin")
  ## zone D had only that rule, so it is ignored; the other rules still apply
  expect_identical(names(layers), c("A", "B", "C"))
  rot <- terra::values(timberSupply::rotationAgeMap(layers, L$rasterToMatch, 100))[, 1]
  expect_identical(rot, expectedRotation)
})

test_that("light validation: missing columns, missing zone layers, missing parameters", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  bad <- hc
  bad$rules <- data.table::copy(hc$rules)[, zoneLayer := NULL]
  expect_error(rotationLayersFromConstraints(bad, L$rasterToMatch), "zoneLayer")
  bad <- hc
  bad$zones <- hc$zones[[1:2]]
  expect_error(rotationLayersFromConstraints(bad, L$rasterToMatch), "C")
  bad <- hc
  bad$rules <- data.table::copy(hc$rules)[ruleID == "b1", minAge := NA_real_]
  expect_error(rotationLayersFromConstraints(bad, L$rasterToMatch), "b1.*minAge")
})

runConstraints <- function(objects, params = list()) {
  L <- toyLandscape()
  set.seed(1)
  sim <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2024),
    modules = moduleName,
    paths = testPaths,
    params = setNames(list(modifyList(list(hanzlik = TRUE, harvestType = "clearcut",
                                           maxPatchSizetoHarvest = 1, .plots = NA,
                                           .plotInitialTime = NA), params)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = list("1" = 0.1)), objects)
  )
  SpaDES.core::spades(sim, debug = FALSE)
}

## the fixture of test-spatialConstraints.R: 1-4 protected, 5-6 on a 200-year rotation
spatialFixture <- function(template) {
  sc <- terra::rast(template)
  sc[] <- 0
  sc[1:4] <- NA
  sc[5:6] <- 200
  sc
}
constraintsFixture <- function(template) {
  zones <- c(zoneLayer(template, 1:4), zoneLayer(template, 5:6))
  names(zones) <- c("protected", "longRotation")
  list(zones = zones,
       rules = rbind(ruleRow("p1", "protected", "noHarvest"),
                     ruleRow("r1", "longRotation", "minAge", minAge = 200)))
}

test_that("useHarvestConstraints gives the same harvest as the equivalent spatialConstraints", {
  L <- toyLandscape()
  ref <- runConstraints(list(spatialConstraints = spatialFixture(L$rasterToMatch)))
  sim <- runConstraints(list(harvestConstraints = constraintsFixture(L$rasterToMatch)),
                        list(useHarvestConstraints = TRUE))
  expect_gt(nrow(ref$harvestSummary), 0)
  expect_false(any(sim$harvestSummary$pixelIndex %in% 1:4))
  expect_identical(sim$harvestSummary, ref$harvestSummary)
  expect_identical(sim$hanzlikStats, ref$hanzlikStats)
})

test_that("harvestConstraints are ignored unless useHarvestConstraints is TRUE", {
  L <- toyLandscape()
  ref <- runConstraints(list())
  sim <- runConstraints(list(harvestConstraints = constraintsFixture(L$rasterToMatch)))
  expect_identical(sim$harvestSummary, ref$harvestSummary)
})

test_that("useHarvestConstraints needs harvestConstraints, and not spatialConstraints as well", {
  L <- toyLandscape()
  expect_error(runConstraints(list(), list(useHarvestConstraints = TRUE)),
               "harvestConstraints")
  expect_error(runConstraints(list(harvestConstraints = constraintsFixture(L$rasterToMatch),
                                   spatialConstraints = spatialFixture(L$rasterToMatch)),
                              list(useHarvestConstraints = TRUE)),
               "supply one of them")
})
