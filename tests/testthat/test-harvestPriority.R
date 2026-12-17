## harvestPriority sets the priority of every harvest event, the first and the rescheduled ones.

runHarvests <- function(params = list()) {
  L <- toyLandscape()
  sim <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2022),
    modules = moduleName,
    paths = testPaths,
    params = setNames(list(c(list(hanzlik = TRUE, harvestType = "clearcut", maxPatchSizetoHarvest = 2,
                                  .plots = NA, .plotInitialTime = NA), params)), moduleName),
    objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                list(harvestTarget = list("1" = 0.1)))
  )
  set.seed(2)
  SpaDES.core::spades(sim, debug = FALSE)
}

harvestEvents <- function(sim) {
  ev <- as.data.frame(SpaDES.core::completed(sim))
  ev[ev$moduleName == moduleName & ev$eventType == "harvest", ]
}

test_that("by default the harvest keeps the SpaDES.core default priority", {
  expect_identical(SpaDES.core::.normal(), 5)
  ev <- harvestEvents(runHarvests())
  expect_identical(ev$eventTime, c(2020, 2021, 2022))
  expect_identical(ev$eventPriority, rep(5, 3))
})

test_that("harvestPriority applies to every year's harvest and does not change what is cut", {
  sim <- runHarvests(list(harvestPriority = 2.5))
  ev <- harvestEvents(sim)
  expect_identical(ev$eventTime, c(2020, 2021, 2022))
  expect_identical(ev$eventPriority, rep(2.5, 3))
  expect_gt(nrow(sim$harvestSummary), 0)
  expect_equal(as.data.frame(sim$harvestSummary), as.data.frame(runHarvests()$harvestSummary))
})
