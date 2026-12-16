## rasterToMatch made by another module's init (as fireSense_ELFs does), so absent during .inputObjects.

## Writes a module that makes `objects` (of toyLandscape()) in its init; returns its folder
writeGridMaker <- function(objects) {
  root <- withr::local_tempdir(.local_envir = parent.frame())
  dir.create(file.path(root, "gridMaker"))
  saveRDS(lapply(objects, function(o) if (inherits(o, "SpatRaster")) terra::wrap(o) else o),
          file.path(root, "gridMaker", "objects.rds"))
  outs <- paste0('createsOutput("', names(objects), '", NA_character_, "")', collapse = ", ")
  writeLines(c(
    'defineModule(sim, list(name = "gridMaker", description = "", keywords = "", authors = person("A", "B"),',
    '  childModules = character(0), version = list(gridMaker = "0.0.1"), timeframe = as.POSIXlt(c(NA, NA)),',
    '  timeunit = "year", citation = list(), documentation = list(), reqdPkgs = list("terra"),',
    '  parameters = rbind(defineParameter(".useCache", "logical", FALSE, NA, NA, "")),',
    '  inputObjects = bindrows(expectsInput(NA_character_, NA_character_, NA_character_)),',
    paste0('  outputObjects = bindrows(', outs, ')))'),
    'doEvent.gridMaker <- function(sim, eventTime, eventType) {',
    '  if (eventType == "init") {',
    paste0('    objs <- readRDS("', file.path(root, "gridMaker", "objects.rds"), '")'),
    '    for (o in names(objs)) sim[[o]] <- if (inherits(objs[[o]], "PackedSpatRaster")) terra::unwrap(objs[[o]]) else objs[[o]]',
    '  }',
    '  invisible(sim)',
    '}'), file.path(root, "gridMaker", "gridMaker.R"))
  root
}

runWithGridMaker <- function(made, objects = list(), params = list(), modules = c(moduleName, "gridMaker"),
                             years = 2, inputPath = testPaths$inputPath) {
  gridPath <- writeGridMaker(made)
  sim <- SpaDES.core::simInit(
    times = list(start = 2020, end = 2020 + years - 1),
    modules = as.list(modules),
    paths = modifyList(testPaths, list(modulePath = c(modulePath, gridPath), inputPath = inputPath)),
    params = setNames(list(modifyList(list(.plots = NA, .plotInitialTime = NA), params)), moduleName),
    objects = objects
  )
  set.seed(1)
  list(init = sim, done = SpaDES.core::spades(sim, debug = FALSE))
}

test_that("the grid from another module's init: missing inputs are made at the first harvest", {
  L <- toyLandscape()
  ## this module listed first or last
  for (modules in list(c(moduleName, "gridMaker"), c("gridMaker", moduleName))) {
    out <- runWithGridMaker(L[c("rasterToMatch", "pixelGroupMap", "cohortData")],
                            objects = L["thlb"], modules = modules)
    expect_true(all(terra::values(out$done$planningArea)[, 1] == 1))
    expect_identical(out$done$harvestTarget, list("1" = 0.01))
    expect_gt(nrow(out$done$harvestSummary), 0L)
    ## the real landscape was used, not the stand-in cohort
    expect_setequal(terra::values(out$done$pixelGroupMap)[, 1], 1:2)
    expect_identical(sort(unique(out$done$harvestSummary$year)), 2020:2021)
  }
})

test_that("inputs another module makes in its init are kept", {
  L <- toyLandscape()
  thlb <- L$thlb
  thlb[1:15] <- NA          # one harvestable pixel, 16, in pixelGroup 2 (too young)
  thlb[8] <- 1              # and pixel 8, old enough
  out <- runWithGridMaker(c(L[c("rasterToMatch", "pixelGroupMap", "cohortData")], list(thlb = thlb)), years = 1)
  expect_identical(which(!is.na(terra::values(out$done$thlb)[, 1])), c(8L, 16L))
  expect_identical(unique(out$done$harvestSummary$pixelIndex), 8L)
})

test_that("the same cut as with the grid supplied by the user", {
  L <- toyLandscape()
  late <- runWithGridMaker(L[c("rasterToMatch", "pixelGroupMap", "cohortData")], objects = L["thlb"])$done
  sim <- SpaDES.core::simInit(times = list(start = 2020, end = 2021), modules = moduleName, paths = testPaths,
                              params = setNames(list(list(.plots = NA, .plotInitialTime = NA)), moduleName),
                              objects = L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb")])
  ## a supplied grid: the defaults are there after simInit(), as before
  expect_false(is.null(sim$planningArea))
  expect_false(is.null(sim$timeSinceHarvest))
  set.seed(1)
  now <- SpaDES.core::spades(sim, debug = FALSE)
  expect_equal(late$harvestSummary, now$harvestSummary)
  expect_equal(terra::values(late$cumulativeHarvestMap), terra::values(now$cumulativeHarvestMap))
})

test_that("cached .inputObjects and init do not lose the late inputs", {
  L <- toyLandscape()
  for (i in 1:2) { # the second run reads the cache
    out <- runWithGridMaker(L[c("rasterToMatch", "pixelGroupMap", "cohortData")], objects = L["thlb"],
                            params = list(.useCache = c(".inputObjects", "init")))
    expect_gt(nrow(out$done$harvestSummary), 0L)
    expect_false(is.null(out$done$planningArea))
  }
})

test_that("a grid that no module makes stops at the first harvest, naming it", {
  L <- toyLandscape()
  bad <- L[c("pixelGroupMap", "cohortData")]
  gridPath <- writeGridMaker(c(bad, list(rasterToMatch = NULL)["none"]))
  ## gridMaker declares rasterToMatch but makes none
  f <- file.path(gridPath, "gridMaker", "gridMaker.R")
  code <- sub('outputObjects = bindrows\\(', 'outputObjects = bindrows(createsOutput("rasterToMatch", "SpatRaster", ""), ', readLines(f))
  writeLines(code, f)
  sim <- SpaDES.core::simInit(times = list(start = 2020, end = 2020), modules = list("gridMaker", moduleName),
                              paths = modifyList(testPaths, list(modulePath = c(modulePath, gridPath))),
                              params = setNames(list(list(.plots = NA, .plotInitialTime = NA)), moduleName))
  expect_error(SpaDES.core::spades(sim, debug = FALSE), "no module has made `rasterToMatch`")
})
