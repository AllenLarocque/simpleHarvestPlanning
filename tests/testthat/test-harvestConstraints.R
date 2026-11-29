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
                    belowAge = NA_real_, rotationAge = NA_real_) {
  data.table::data.table(ruleID = ruleID, zoneLayer = zoneLayer, type = type,
                         category = "test", minAge = minAge, maxShare = maxShare,
                         belowAge = belowAge, rotationAge = rotationAge, source = "test")
}

## zone A: noHarvest on 1-4; zone B: rotation 80 on 3-8;
## zone C: maxShareBelowAge (0.25, 30) and rotation 60 on 7-10
threeZones <- function(template) {
  zones <- c(zoneLayer(template, 1:4), zoneLayer(template, 3:8), zoneLayer(template, 7:10))
  names(zones) <- c("A", "B", "C")
  rules <- rbind(ruleRow("a1", "A", "noHarvest"),
                 ruleRow("b1", "B", "rotation", rotationAge = 80),
                 ruleRow("c1", "C", "maxShareBelowAge", maxShare = 0.25, belowAge = 30),
                 ruleRow("c2", "C", "rotation", rotationAge = 60))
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
  bad$rules <- data.table::copy(hc$rules)[ruleID == "b1", rotationAge := NA_real_]
  expect_error(rotationLayersFromConstraints(bad, L$rasterToMatch), "b1.*rotationAge")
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
                     ruleRow("r1", "longRotation", "rotation", rotationAge = 200)))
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

test_that("rule values out of range stop, naming the rule and column", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  withValue <- function(id, col, val) {
    bad <- hc
    bad$rules <- data.table::copy(hc$rules)
    bad$rules[ruleID == id, (col) := val]
    bad
  }
  expect_error(rotationLayersFromConstraints(withValue("c1", "maxShare", 0), L$rasterToMatch),
               "c1.*maxShare")
  expect_error(rotationLayersFromConstraints(withValue("c1", "maxShare", -0.5), L$rasterToMatch),
               "c1.*maxShare")
  expect_error(rotationLayersFromConstraints(withValue("c1", "maxShare", 1.5), L$rasterToMatch),
               "c1.*maxShare")
  expect_error(rotationLayersFromConstraints(withValue("c1", "belowAge", 0), L$rasterToMatch),
               "c1.*belowAge")
  expect_error(rotationLayersFromConstraints(withValue("b1", "rotationAge", 0), L$rasterToMatch),
               "b1.*rotationAge")
  expect_error(rotationLayersFromConstraints(withValue("b1", "rotationAge", -5), L$rasterToMatch),
               "b1.*rotationAge")
  expect_error(rotationLayersFromConstraints(withValue("b1", "rotationAge", Inf),
                                             L$rasterToMatch),
               "b1.*rotationAge")
  hcM <- hc
  hcM$rules <- rbind(hc$rules, ruleRow("b2", "B", "minAge", minAge = 0))
  expect_error(rotationLayersFromConstraints(hcM, L$rasterToMatch), "b2.*minAge")
  hcM$rules <- rbind(hc$rules, ruleRow("b2", "B", "minAge", minAge = Inf))
  expect_error(rotationLayersFromConstraints(hcM, L$rasterToMatch), "b2.*minAge")
  ## maxShare = 1 is allowed
  expect_s4_class(rotationLayersFromConstraints(withValue("c1", "maxShare", 1), L$rasterToMatch),
                  "SpatRaster")
})

test_that("factor type, zoneLayer and ruleID columns are read by their labels", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  hcF <- hc
  hcF$rules <- data.table::copy(hc$rules)
  for (col in c("type", "zoneLayer", "ruleID"))
    data.table::set(hcF$rules, j = col, value = factor(hcF$rules[[col]]))
  layers <- rotationLayersFromConstraints(hcF, L$rasterToMatch)
  expect_identical(names(layers), c("A", "B", "C"))
  rot <- terra::values(timberSupply::rotationAgeMap(layers, L$rasterToMatch, 100))[, 1]
  expect_identical(rot, expectedRotation)
  ## the caller's table is not modified
  expect_true(is.factor(hcF$rules$type))
})

test_that("duplicate zone layer names stop", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  names(hc$zones) <- c("A", "B", "B")
  expect_error(rotationLayersFromConstraints(hc, L$rasterToMatch), "duplicate.*B")
})

test_that("skipUnsupportedConstraints = TRUE in a run: warning, the other rules still apply", {
  L <- toyLandscape()
  hc <- constraintsFixture(L$rasterToMatch)
  hc$zones <- c(hc$zones, setNames(zoneLayer(L$rasterToMatch, 9:16), "seral"))
  hc$rules <- rbind(hc$rules, ruleRow("s1", "seral", "earlySeralWithin"))
  expect_error(runConstraints(list(harvestConstraints = hc), list(useHarvestConstraints = TRUE)),
               "earlySeralWithin.*s1")
  ref <- runConstraints(list(spatialConstraints = spatialFixture(L$rasterToMatch)))
  expect_warning(
    sim <- runConstraints(list(harvestConstraints = hc),
                          list(useHarvestConstraints = TRUE, skipUnsupportedConstraints = TRUE)),
    "earlySeralWithin")
  expect_gt(nrow(sim$harvestSummary), 0)
  expect_false(any(sim$harvestSummary$pixelIndex %in% 1:4))
  expect_identical(sim$harvestSummary, ref$harvestSummary)
})

## --- rotation and minAge types -----------------------------------------------------------

test_that("rotation rules give the zone rotation the old minAge mapping gave", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  layers <- rotationLayersFromConstraints(hc, L$rasterToMatch)
  expect_identical(terra::values(layers[["B"]])[, 1], c(rep(0, 2), rep(80, 6), rep(0, 8)))
  rot <- terra::values(timberSupply::rotationAgeMap(layers, L$rasterToMatch, 100))[, 1]
  expect_identical(rot, expectedRotation)
})

test_that("a minAge rule does not change the rotation; it gives a per-pixel age floor", {
  L <- toyLandscape()
  hc <- threeZones(L$rasterToMatch)
  ## zone D (minAge 120) on 9-12 and zone E (minAge 90) on 11-14: the floor is the largest
  hc$zones <- c(hc$zones, setNames(zoneLayer(L$rasterToMatch, 9:12), "D"),
                setNames(zoneLayer(L$rasterToMatch, 11:14), "E"))
  hc$rules <- rbind(hc$rules, ruleRow("d1", "D", "minAge", minAge = 120),
                    ruleRow("e1", "E", "minAge", minAge = 90),
                    ruleRow("b2", "B", "minAge", minAge = 70))
  pin <- constraintsToPlanningInputs(hc, L$rasterToMatch)
  rot <- terra::values(timberSupply::rotationAgeMap(pin$rotationLayers, L$rasterToMatch, 100))[, 1]
  expect_identical(rot, expectedRotation)
  expect_identical(pin$minAgeFloor, c(NA, NA, rep(70, 6), 120, 120, 120, 120, 90, 90, NA, NA))
  ## rotationLayersFromConstraints() is the rotation part
  expect_identical(terra::values(rotationLayersFromConstraints(hc, L$rasterToMatch)),
                   terra::values(pin$rotationLayers))
  ## no minAge rule: no floor
  expect_null(constraintsToPlanningInputs(threeZones(L$rasterToMatch),
                                          L$rasterToMatch)$minAgeFloor)
})

test_that("a zone with only minAge rules adds no rotation", {
  L <- toyLandscape()
  zones <- setNames(zoneLayer(L$rasterToMatch, 1:8), "M")
  hc <- list(zones = zones, rules = ruleRow("m1", "M", "minAge", minAge = 100))
  layers <- rotationLayersFromConstraints(hc, L$rasterToMatch)
  rot <- terra::values(timberSupply::rotationAgeMap(layers, L$rasterToMatch, 100))[, 1]
  expect_identical(rot, rep(100, 16))
  expect_identical(constraintsToPlanningInputs(hc, L$rasterToMatch)$minAgeFloor,
                   c(rep(100, 8), rep(NA, 8)))
})

## Pixels 1-8 (pixelGroup 1) have B-weighted age 73.1; 9-16 (pixelGroup 2) 26. With the
## default minAgesToHarvest = 50, pixels 1-8 are eligible.
floorConstraints <- function(template) {
  zones <- c(zoneLayer(template, 1:4), zoneLayer(template, 5:6))
  names(zones) <- c("old", "lowFloor")
  list(zones = zones,
       rules = rbind(ruleRow("o1", "old", "minAge", minAge = 100),       # above 73: not cut
                     ruleRow("l1", "lowFloor", "minAge", minAge = 70)))  # below 73: can be cut
}

runFloor <- function(params = list(), objects = list(), harvestTarget = list("1" = 1),
                     seed = 4) {
  L <- toyLandscape()
  set.seed(seed)
  sim <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2020),
    modules = moduleName,
    paths = testPaths,
    params = setNames(list(modifyList(list(hanzlik = FALSE, harvestType = "clearcut",
                                           maxPatchSizetoHarvest = 8, .plots = NA,
                                           .plotInitialTime = NA), params)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = harvestTarget), objects)
  )
  SpaDES.core::spades(sim, debug = FALSE)
}

test_that("minAge floor without Hanzlik: below the zone minAge is not cut, above both can be", {
  L <- toyLandscape()
  ref <- runFloor()
  expect_setequal(unique(ref$harvestSummary$pixelIndex), 1:8)
  sim <- runFloor(list(useHarvestConstraints = TRUE),
                  list(harvestConstraints = floorConstraints(L$rasterToMatch)))
  cut <- unique(sim$harvestSummary$pixelIndex)
  expect_false(any(cut %in% 1:4))
  expect_true(all(5:6 %in% cut))
  expect_setequal(cut, 5:8)
})

test_that("minAge floor with Hanzlik: below the zone minAge is not cut, above both can be", {
  L <- toyLandscape()
  cuts <- lapply(1:5, function(seed) {
    sim <- runFloor(list(useHarvestConstraints = TRUE, hanzlik = TRUE),
                    list(harvestConstraints = floorConstraints(L$rasterToMatch)), seed = seed)
    unique(sim$harvestSummary$pixelIndex)
  })
  expect_false(any(unlist(cuts) %in% 1:4))
  expect_true(any(unlist(cuts) %in% 5:6))
  ## the floor does not change the rotation, so not the Hanzlik target either
  ref <- runFloor(list(hanzlik = TRUE))
  sim <- runFloor(list(useHarvestConstraints = TRUE, hanzlik = TRUE),
                  list(harvestConstraints = floorConstraints(L$rasterToMatch)))
  expect_identical(sim$hanzlikStats, ref$hanzlikStats)
})

test_that("minAge floor reads stand ages from the standInventory when it is used", {
  L <- toyLandscape()
  inv <- data.table::data.table(pixelIndex = 1:16, standID = rep(1:2, each = 8), year = 2020L,
                                age = c(rep(90, 4), rep(75, 4), rep(26, 8)),
                                leadingSpecies = rep(c("Pice_mar", "Pice_mar"), each = 8))
  hc <- floorConstraints(L$rasterToMatch)
  hc$rules[ruleID == "o1", minAge := 85]   # 90 >= 85: pixels 1-4 can now be cut
  hc$rules[ruleID == "l1", minAge := 80]   # 75 < 80: pixels 5-6 cannot
  sim <- runFloor(list(useHarvestConstraints = TRUE, useStandInventory = TRUE),
                  list(harvestConstraints = hc, standInventory = inv))
  expect_setequal(unique(sim$harvestSummary$pixelIndex), c(1:4, 7:8))
})

test_that("no minAge rule in a run: harvest as with the rotation mapping alone", {
  L <- toyLandscape()
  ref <- runFloor(objects = list(spatialConstraints = spatialFixture(L$rasterToMatch)))
  sim <- runFloor(list(useHarvestConstraints = TRUE),
                  list(harvestConstraints = constraintsFixture(L$rasterToMatch)))
  expect_identical(sim$harvestSummary, ref$harvestSummary)
})
