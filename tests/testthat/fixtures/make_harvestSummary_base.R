## How harvestSummary_base.rds was made (run once, not by the test suite):
##   git worktree add <scratch>/simpleHarvestPlanning fa754cd   # base, before the planned-rows parameters
##   cp tests/testthat/helper-landscape.R <scratch>/simpleHarvestPlanning/tests/testthat/
##   Rscript tests/testthat/fixtures/make_harvestSummary_base.R <scratch>/simpleHarvestPlanning <out.rds>
## It runs the same seeded toy simulation as `runPlanned()` in test-plannedRows.R, at defaults.
args <- commandArgs(TRUE)
root <- normalizePath(args[1]); out <- args[2]
library(data.table); library(SpaDES.core)
source(file.path(root, "tests", "testthat", "helper-landscape.R"))
tmp <- tempfile(); for (d in c("cache", "inputs", "outputs")) dir.create(file.path(tmp, d), recursive = TRUE)
paths <- list(cachePath = file.path(tmp, "cache"), inputPath = file.path(tmp, "inputs"),
              modulePath = dirname(root), outputPath = file.path(tmp, "outputs"))
options(spades.moduleCodeChecks = FALSE, spades.moduleDocument = FALSE, spades.useRequire = FALSE)
set.seed(2)
L <- toyLandscape()
sim <- simInit(times = list(start = 2020, end = 2021), modules = basename(root), paths = paths,
               params = setNames(list(list(hanzlik = TRUE, harvestType = "clearcut", maxPatchSizetoHarvest = 2,
                                           .plots = NA, .plotInitialTime = NA)), basename(root)),
               objects = c(L[c("rasterToMatch", "pixelGroupMap", "cohortData", "thlb", "planningArea")],
                           list(harvestTarget = list("1" = 0.1))))
sim <- spades(sim, debug = FALSE)
saveRDS(as.data.frame(sim$harvestSummary), out)
