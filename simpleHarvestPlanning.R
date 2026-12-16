defineModule(sim, list(
  name = "simpleHarvestPlanning",
  description = paste("This is a very simplistic harvest module designed to interface with the LandR suite of modules",
                      "It will create a raster of harvested patches, but will not simulate actual harvest.",
                      "Should be paired with LandRCBM_partialDisturbance, which removes the cohorts it flags."),
  keywords = c("harvest", "LandR", "rstCurrentHarvest"),
  authors = c(
    person(c("Ian"), "Eddy", email = "ian.eddy@canada.ca", role = c("aut", "cre")),
    person("Parvin", "Kalantari", email = "parvin.kalantari@nrcan-rncan.gc.ca", role = c("aut","ctb"))
  ),
  childModules = character(0),
  version = list(SpaDES.core = "0.2.5.9008", simpleHarvestPlanning = "0.1.0.9011"),
  timeframe = as.POSIXlt(c(NA, NA)),
  timeunit = "year",
  citation = list("citation.bib"),
  documentation = list("README.md", "simpleHarvestPlanning.Rmd"),
  reqdPkgs = list("data.table", "httr2", "PredictiveEcology/LandR@development (>= 1.1.5.9055)",
                  'sf', 'magrittr', 'fasterize', "terra",
                  "reproducible", "SpaDES.tools", "ggplot2", "googledrive",
                  "PredictiveEcology/timberSupply@development"),
  parameters = rbind(
    # Simulation/plotting controls
    defineParameter(".plotInitialTime", "numeric", start(sim), NA, NA,
                    "This is here for backwards compatibility. Please use `.plots`"),
    defineParameter(".plots", "character", "png", NA, NA,
                    "This describes the type of 'plotting' to do. See `?Plots` for possible types. To omit, set to NA"),
    defineParameter(".plotInterval", "numeric", 1, NA, NA,
                    "Years between harvest maps (currentHarvest, cumulativeHarvest). NA: one map, at .plotInitialTime"),
    defineParameter(".saveInitialTime", "numeric", NA, NA, NA,
                    "This describes the simulation time at which the first save event should occur"),
    defineParameter(".saveInterval", "numeric", NA, NA, NA,
                    "This describes the simulation time interval between save events"),
    defineParameter(".useCache", "logical", FALSE, NA, NA, "Should this entire module be run with caching activated?
                    This is generally intended for data-type modules, where stochasticity and time are not relevant"),
    defineParameter("summaryInterval", "numeric", 10, NA, NA,
                    "Years between the summary time-series plots (AAC vs cut etc.); they are also drawn at the end. NA: only at the end"),
    # Harvest controls
    defineParameter("startTime", "numeric", start(sim), NA, NA,
                    desc = "Simulation time at which to initiate harvesting"),
    defineParameter("minAgesToHarvest", "numeric", 50, 1, NA,
                    desc =  "minimum ages of trees to harvest"),
    defineParameter("maxPatchSizetoHarvest", "numeric", 10, 1, NA,
                    desc = "maximum size for harvestable patches, in pixels"),
    defineParameter("spreadProb", "numeric", 1, 0.01, 1,
                    desc = paste("spread prob when determing harvest patch size. Larger spreadProb yields cuts closer to max.",
                                 "Exceeding 1 will likely result in harvest patches that are maximum size")),
    defineParameter("verbose", "numeric", 0, 0, 1,
                    desc = "if 1, print more detailed messaging about harvest"),
    defineParameter("hanzlik", "logical", default = FALSE, NA, NA,
                    desc = paste("toggles whether or not the Hanzlik formula is used to determine harvest:",
                                 "annual cut = Vm / R + I, in biomass, per planningArea on the thlb.",
                                 "Vm = biomass of cohorts aged `rotationAge` or more, R = `rotationAge`,",
                                 "I = mean annual increment (B / age) of younger cohorts.")),
    defineParameter("rotationAge", "numeric", NA, 1, NA,
                    desc = paste("Rotation age (R) in the Hanzlik formula. NA uses `minAgesToHarvest`.",
                                 "`spatialConstraints` override it where they apply.")),
    defineParameter("harvestType", "character", "partial", NA, NA,
                    desc = paste("What is cut in a harvested pixel. 'partial': only the cohorts of the species",
                                 "the pixel was selected under (its dominant species). 'clearcut': the cohorts",
                                 "of every species. Either way, only cohorts aged `minAgesToHarvest` or more.",
                                 "Expressed through `speciesHarvestMaps`.")),
    defineParameter("harvestPriority", "numeric", 5, NA, NA,
                    desc = paste("Event priority of the `harvest` event (lower runs earlier within a year).",
                                 "The default, 5, is the SpaDES.core default (`.normal()`), so it is unchanged.",
                                 "Set it lower than the priority of a module that applies the planned harvest",
                                 "if that module must run after this one.")),
    defineParameter("writeDisturbanceTable", "logical", FALSE, NA, NA,
                    desc = paste("If TRUE, each year's cut cohorts are also appended, one row per cohort, to",
                                 "`disturbanceTable` as planned rows (stage 'planned', the planned columns of",
                                 "`disturbanceTable::disturbanceTableColumns()`). FALSE leaves the module",
                                 "as it was and creates no `disturbanceTable`.")),
    defineParameter("harvestPrescription", "character", NA_character_, NA, NA,
                    desc = paste("Value of the `prescription` column of the planned rows. Only used when",
                                 "`writeDisturbanceTable` is TRUE.")),
    defineParameter("useStandInventory", "logical", FALSE, NA, NA,
                    desc = paste("If TRUE, each pixel's stand age and leading species are read from",
                                 "`standInventory` (columns `age`, `leadingSpecies`, `standID`) instead of",
                                 "being computed from `cohortData`. Its `year` must be the current year.",
                                 "Pixels with NA `age`, or absent from it, are not harvested. `cohortData`",
                                 "is still used for the Hanzlik target and for the cohorts cut.")),
    defineParameter("useHarvestConstraints", "logical", FALSE, NA, NA,
                    desc = paste("If TRUE, rotation ages and no-harvest areas come from `harvestConstraints`",
                                 "(zones and rules) instead of `spatialConstraints`; supply only one of them.",
                                 "Each zone's rotation is the largest of its rules': `noHarvest` = no harvest,",
                                 "`rotation` = rotationAge, `maxShareBelowAge` = belowAge / maxShare.",
                                 "A `minAge` rule sets no rotation: a pixel in the zone is harvested only if its",
                                 "stand age is at least the largest minAge of the zones covering it (as well as",
                                 "`minAgesToHarvest`), with or without Hanzlik.")),
    defineParameter("harvestAreaTarget", "numeric", NA_real_, 0, NA,
                    desc = paste("Harvested area per year, in ha. NA (default): the cut is the target share",
                                 "of each stratum's available pixels, as above. A number: each year's cut is",
                                 "this area, in true cell areas (`terra::cellSize()`, so a grid that is not",
                                 "equal-area is counted correctly). It is shared among the strata (rotation",
                                 "age, planningArea and species) in proportion to the area each would cut at",
                                 "its own target (Hanzlik or `harvestTarget`), so the module's targets set",
                                 "where it is cut and this parameter how much; no stratum cuts more than its",
                                 "available area. Each stratum is cut by area: patches are seeded until its",
                                 "cut reaches its share, then trimmed to the pixels whose area is closest to",
                                 "it (within half a cell). If the target exceeds the available area,",
                                 "everything available is cut, with a message.")),
    defineParameter("skipUnsupportedConstraints", "logical", FALSE, NA, NA,
                    desc = paste("With `useHarvestConstraints = TRUE`: a rule of a type other than",
                                 "`noHarvest`, `minAge`, `rotation` or `maxShareBelowAge` stops the run. If TRUE, such",
                                 "rules are ignored with a warning instead."))
  ),
  
  # inputObjects
  inputObjects = rbind(
    expectsInput(objectName = "disturbanceTable", objectClass = "data.table",
                 desc = paste("Optional. Table of disturbance rows shared between modules. Planned rows are",
                              "appended to it when `writeDisturbanceTable` is TRUE; created if absent.")),
    expectsInput(objectName = "planningArea", objectClass = "SpatRaster",
                 desc = "Raster of planning area ids"),
    expectsInput(objectName = "harvestTarget", objectClass = "list",
                 desc = "List containing the harvest targets for each planningArea. Can optionally be defined per species in a planningArea"),
    expectsInput(objectName = "cohortData", objectClass = "data.table",
                 desc = "table with pixelGroup, age, species, and biomass of cohorts"),
    expectsInput(objectName = "cumulativeHarvestMap", objectClass = "SpatRaster",
                 desc = "cumulative harvest in raster form"),
    expectsInput(objectName = "pixelGroupMap", objectClass = "SpatRaster",
                 desc = "Raster of pixelGroup locations"),
    expectsInput(objectName = "rasterToMatch", objectClass = "SpatRaster",
                 desc = "Template raster"),
    expectsInput(objectName = "studyArea", objectClass = "SpatVector",
                 desc = "Study area polygon"),
    expectsInput(objectName = "thlb", objectClass = "SpatRaster",
                 desc = "Harvestable pixels mask"),
    expectsInput(objectName = "sppColorVect", objectClass = "character",
                 desc = "Optional. Colours by species code, for the summary plots."),
    expectsInput(objectName = "spatialConstraints", objectClass = "SpatRaster",
                 desc = paste("Optional. One layer per constraint (e.g. protected, plannedProtected), holding",
                              "the rotation age that applies there, NA = no harvest, and 0 where it does not apply.",
                              "Where layers overlap the longest rotation wins; elsewhere `rotationAge` applies.",
                              "NA pixels are never harvested; with `hanzlik = TRUE`, each rotation age gets",
                              "its own AAC, target and pixel selection. If not supplied, there are no constraints.")),
    expectsInput(objectName = "standInventory", objectClass = "data.table",
                 desc = paste("Optional; read only when `useStandInventory` is TRUE. One row per forested",
                              "pixel for one year: pixelIndex, standID, year, age, leadingSpecies (and",
                              "stratum, curveID, volume, not used here).")),
    expectsInput(objectName = "harvestConstraints", objectClass = "list",
                 desc = paste("Optional; read only when `useHarvestConstraints` is TRUE. `list(zones, rules)`:",
                              "`zones` a SpatRaster with one named layer per zone (1 inside, NA outside),",
                              "`rules` a data.table (ruleID, zoneLayer, type, minAge, maxShare, belowAge,",
                              "rotationAge, ...). Converted to rotation ages and a per-pixel minimum age by",
                              "`constraintsToPlanningInputs()`.")),
    expectsInput(objectName ="timeSinceHarvest", objectClass = "SpatRaster",
                 desc = "map of time since last harvest; new harvests start at 0")
  ),
  
  # objectClass
  outputObjects = rbind(
    createsOutput(objectName = "disturbanceTable", objectClass = "data.table",
                  desc = paste("Only when `writeDisturbanceTable` is TRUE: planned rows (one per cut cohort)",
                               "appended to the shared disturbance table.")),
    createsOutput(objectName = "rstCurrentHarvest", objectClass = "SpatRaster",
                  desc = paste("Binary raster representing with 1 representing harvested pixels and 0 non-harvested forest.",
                               "NA values represent non-forest")),
    createsOutput(objectName = "cumulativeHarvestMap", objectClass = "SpatRaster",
                  desc = "cumulative harvest in raster form"),
    createsOutput(objectName = "harvestSummary", objectClass = "data.table",
                  desc = paste("One row per year, pixel and cohort cut, with speciesCode, age, B and",
                               "planningArea, at the time of selection. Only the cohorts cut, so sum(B) is",
                               "the biomass harvested.")),
    createsOutput(objectName = "harvestStats", objectClass = "data.table",
                  desc = paste("Per year, planningArea and species: pixels available, expected and cut,",
                               "and the target used.")),
    createsOutput(objectName = "speciesHarvestMaps", objectClass = "list",
                  desc = "List of binary SpatRasters representing harvested pixels per species.
                          Each raster has 1 for harvested pixels and 0 for non-harvested pixels."),
    createsOutput(objectName = "harvestPerformance", objectClass = "list",
                  desc = "List with observed vs expected harvest summaries per year and per planning area"),
    createsOutput(objectName = "hanzlikStats", objectClass = "data.table",
                  desc = paste("With `hanzlik = TRUE`, one row per year, planningArea and rotation age:",
                               "Vm, I, AAC and Bharvestable (sum of B in g/m2 over pixels) and the target.")),
    createsOutput(objectName = "harvestTarget", objectClass = "list",
                  desc = paste("With `hanzlik = TRUE`, replaced every year by the Hanzlik target of each",
                               "planningArea, for the longest rotation age on the thlb that year; every",
                               "rotation age's target is in `hanzlikStats`. Otherwise unchanged.")),
    createsOutput(objectName = "thlb", objectClass = "SpatRaster",
                  desc = "Harvestable pixels mask"),
    createsOutput(objectName = "timeSinceHarvest", objectClass = "SpatRaster",
                  desc = "Years since each pixel was last harvested; NA = never."))
  
))
#---------------------------------------------------------------------------------------------------
doEvent.simpleHarvestPlanning = function(sim, eventTime, eventType) {
  switch(
    eventType,
    init = {
      sim <- Init(sim)
      
      # schedule future event(s)
      sim <- scheduleEvent(sim, P(sim)$startTime, "simpleHarvestPlanning", "harvest",
                           eventPriority = P(sim)$harvestPriority)
      sim <- scheduleEvent(sim, P(sim)$.plotInitialTime, "simpleHarvestPlanning", "plot",
                           eventPriority = .last())  # after that year's harvest
      if (anyPlotting(P(sim)$.plots)) {
        sim <- scheduleEvent(sim, end(sim), "simpleHarvestPlanning", "plotSummary",
                             eventPriority = .last())
        sim <- scheduleSummary(sim, P(sim)$.plotInitialTime + P(sim)$summaryInterval)
      }
    },

    plotSummary = {
      # time series of the whole run: AAC and harvest, by species, area, age
      ts <- harvestTimeSeries(sim$harvestSummary, sim$hanzlikStats, sim$harvestStats,
                              pixelArea = prod(terra::res(sim$pixelGroupMap)))
      plotArgs <- list(types = P(sim)$.plots, path = figurePath(sim),
                       ggsaveArgs = list(width = 7, height = 5, units = "in", dpi = 300))
      if (NROW(ts$aac))
        do.call(Plots, c(list(ts$aac, fn = plotHarvestAAC, filename = "harvest_AAC_vs_cut"), plotArgs))
      if (NROW(ts$species))
        do.call(Plots, c(list(ts$species, fn = plotHarvestSpecies, cols = sim$sppColorVect,
                              filename = "harvest_biomass_by_species"), plotArgs))
      if (NROW(ts$area))
        do.call(Plots, c(list(ts$area, fn = plotHarvestArea, filename = "harvest_area"), plotArgs))
      if (NROW(ts$age))
        do.call(Plots, c(list(ts$age, fn = plotHarvestAge, filename = "harvest_age"), plotArgs))
      sim <- scheduleSummary(sim, time(sim) + P(sim)$summaryInterval)
    },
    
    plot = {
      if (!is.null(sim$rstCurrentHarvest)) {
        # Create a raster colored by planningArea for harvested pixels
        harvested_map <- sim$rstCurrentHarvest
        harvested_map[harvested_map > 0] <- sim$planningArea[harvested_map[] > 0]
        harvested_map[harvested_map == 0] <- NA  # hide 0 values
        
        # Plot annual harvest
        Plots(harvested_map,
              fn       = plot_raster,
              type     = P(sim)$.plots,
              filename = paste0("currentHarvest_year_", time(sim)),
              title    = paste0("Annual Harvest: year ", time(sim))
        )
        cumulative <- sim$cumulativeHarvestMap
        cumulative[cumulative == 0] <- NA  # never harvested: transparent
        Plots(cumulative,
              fn       = plot_raster,
              type     = P(sim)$.plots,
              filename = paste0("cumulativeHarvest_year_", time(sim)),
              title    = paste0("Cumulative Harvest: year ", time(sim))
        )
      }
      # Reschedule the next plot event
      sim <- scheduleEvent(sim, time(sim) + P(sim)$.plotInterval, "simpleHarvestPlanning", "plot",
                           eventPriority = .last())
    },
    
    harvest = {
      # inputs on the study grid that could not be made before the grid existed (see gridInputs())
      sim <- lateGridInputs(sim)

      # no trees at all (a study area without tree species): nothing to plan or cut this year
      if (NROW(sim$cohortData) == 0L) {
        sim <- noHarvest(sim)
        sim <- scheduleEvent(sim, time(sim) + 1, "simpleHarvestPlanning", "harvest",
                             eventPriority = P(sim)$harvestPriority)
        return(invisible(sim))
      }

      # rotation age of each pixel: spatialConstraints where they apply, else the rotationAge
      # param. Pixels with an NA rotation are never harvested. With Hanzlik, each rotation age
      # is its own harvest: its own AAC, target and pixel selection.
      R <- if (is.na(P(sim)$rotationAge)) P(sim)$minAgesToHarvest else P(sim)$rotationAge
      spatialConstraints <- sim$spatialConstraints
      minAgeFloor <- NULL  # per-pixel minimum harvest age from minAge rules
      if (isTRUE(P(sim)$useHarvestConstraints)) {
        if (is.null(sim$harvestConstraints))
          stop("useHarvestConstraints is TRUE but harvestConstraints is not supplied")
        if (!is.null(sim$spatialConstraints))
          stop("useHarvestConstraints is TRUE and spatialConstraints is also supplied; supply one of them")
        planningInputs <- constraintsToPlanningInputs(
          sim$harvestConstraints, sim$pixelGroupMap,
          skipUnsupported = P(sim)$skipUnsupportedConstraints)
        spatialConstraints <- planningInputs$rotationLayers
        minAgeFloor <- planningInputs$minAgeFloor
      }
      standInventory <- NULL
      if (isTRUE(P(sim)$useStandInventory)) {
        if (is.null(sim$standInventory))
          stop("useStandInventory is TRUE but standInventory is not supplied")
        invMissing <- setdiff(c("pixelIndex", "standID", "year", "age", "leadingSpecies"),
                              names(sim$standInventory))
        if (length(invMissing))
          stop("standInventory is missing column(s): ", paste(invMissing, collapse = ", "))
        ## an empty inventory (no forested pixel) harvests nothing; otherwise it must be this year's
        if (NROW(sim$standInventory) > 0L) {
          invYear <- unique(sim$standInventory$year)
          if (length(invYear) != 1L || is.na(invYear) || invYear != time(sim))
            stop("standInventory is for year ", paste(invYear, collapse = ", "),
                 " but the simulation year is ", time(sim))
        }
        standInventory <- sim$standInventory
      }
      rotationMap <- timberSupply::rotationAgeMap(spatialConstraints, sim$pixelGroupMap, R)
      thlb <- terra::mask(sim$thlb, rotationMap)
      rotations <- if (isTRUE(P(sim)$hanzlik))
        sort(unique(terra::values(rotationMap)[terra::values(thlb) %in% 1])) else NA
      ## with harvestAreaTarget, the strata of every rotation are collected first and the area
      ## shared among them (areaTargetQuotas()) before any pixel is cut
      useAreaTarget <- !is.na(P(sim)$harvestAreaTarget)
      if (useAreaTarget) {
        if (length(P(sim)$harvestAreaTarget) != 1L || !(P(sim)$harvestAreaTarget > 0))
          stop("harvestAreaTarget must be NA or one positive number (ha per year)")
        if (is.null(mod$cellArea_ha))  # true cell areas, ha; the grid does not change
          mod$cellArea_ha <- terra::values(terra::cellSize(sim$pixelGroupMap, unit = "ha", transform = TRUE),
                                           mat = FALSE)
        areaPasses <- list()
      }
      harvestSpread <- list()
      for (rot in rotations) {
        thlbRot <- thlb
        if (!is.na(rot)) {
          thlbRot[rotationMap != rot] <- NA
          sim$harvestTarget <- timberSupply::hanzlikTarget(
            cohortData = sim$cohortData,
            pixelGroupMap = sim$pixelGroupMap,
            planningArea = sim$planningArea,
            thlb = thlbRot,
            minAgesToHarvest = P(sim)$minAgesToHarvest,
            rotationAge = rot,
            verbose = P(sim)$verbose
          )
          sim$hanzlikStats <- rbind(sim$hanzlikStats,
                                    cbind(year = as.integer(time(sim)), attr(sim$harvestTarget, "stats")))
        }

        if (useAreaTarget) {
          areaPasses[[length(areaPasses) + 1]] <- list(thlb = thlbRot, target = sim$harvestTarget)
          next
        }
        harvestSpread[[length(harvestSpread) + 1]] <- harvestSpreadInputs(
          pixelGroupMap = sim$pixelGroupMap,
          cohortData = sim$cohortData,
          thlb = thlbRot,
          planningArea = sim$planningArea,
          spreadProb = P(sim)$spreadProb,
          maxCutSize = P(sim)$maxPatchSizetoHarvest,
          minAgesToHarvest = P(sim)$minAgesToHarvest,
          target = sim$harvestTarget,
          year = as.integer(time(sim)),
          verbose = P(sim)$verbose,
          standInventory = standInventory,
          minAgeFloor = minAgeFloor
        )
      }
      if (useAreaTarget) {
        spreadArgs <- function(pass) list(
          pixelGroupMap = sim$pixelGroupMap, cohortData = sim$cohortData, thlb = pass$thlb,
          planningArea = sim$planningArea, spreadProb = P(sim)$spreadProb,
          maxCutSize = P(sim)$maxPatchSizetoHarvest, minAgesToHarvest = P(sim)$minAgesToHarvest,
          target = pass$target, year = as.integer(time(sim)), verbose = P(sim)$verbose,
          standInventory = standInventory, minAgeFloor = minAgeFloor, cellArea = mod$cellArea_ha)
        strata <- rbindlist(lapply(seq_along(areaPasses), function(i)
          do.call(harvestSpreadInputs, c(spreadArgs(areaPasses[[i]]), strataOnly = TRUE))[, pass := i]))
        quotas <- areaTargetQuotas(strata, P(sim)$harvestAreaTarget, year = time(sim))
        for (i in seq_along(areaPasses))
          harvestSpread[[i]] <- do.call(harvestSpreadInputs,
                                        c(spreadArgs(areaPasses[[i]]), list(pixelQuota = quotas[pass == i])))
      }
      harvestSpread <- combineHarvestSpread(harvestSpread, sim$pixelGroupMap)
      
      # annual harvest map (binary)
      sim$rstCurrentHarvest <- harvestSpread$rstCurrentHarvest
      sim$speciesHarvestMaps <- harvestSpread$speciesHarvestMaps
      
      # update cumulative map if not exists
      if (is.null(sim$cumulativeHarvestMap)) {
        sim$cumulativeHarvestMap <- sim$rstCurrentHarvest
      } else {
        sim$cumulativeHarvestMap <- sim$cumulativeHarvestMap + (sim$rstCurrentHarvest > 0)
      }
      
      # time since harvest
      sim$timeSinceHarvest <- sim$timeSinceHarvest + 1
      sim$timeSinceHarvest[sim$rstCurrentHarvest] <- 0
      sim$speciesHarvestMaps <- harvestSpread$speciesHarvestMaps
      if (identical(P(sim)$harvestType, "clearcut")) {
        # every species is cut wherever any pixel is harvested
        spp <- unique(as.character(sim$cohortData$speciesCode))
        sim$speciesHarvestMaps <- setNames(rep(list(sim$rstCurrentHarvest), length(spp)), spp)
      } else if (!identical(P(sim)$harvestType, "partial")) {
        stop("harvestType must be 'partial' or 'clearcut'")
      }
      
      # Accumulate harvestStats across years
      sim$harvestStats <- rbind(sim$harvestStats, harvestSpread$harvestStats, fill = TRUE)
      year <- as.integer(time(sim))  
      # Initialize once at start
      if (is.null(sim$harvestPerformance)) sim$harvestPerformance <- list()
      
      # Store this year's performance in the list
      sim$harvestPerformance[[as.character(year)]] <- harvestSpread$harvestPerformance
      
      # Identify harvested pixels
      harvested_vals <- as.vector(sim$rstCurrentHarvest)
      
      # Safeguard: only keep pixels with valid pixelGroup
      valid_pixels <- !is.na(terra::values(sim$pixelGroupMap))
      harvested_vals <- harvested_vals & valid_pixels
      
      # Now extract pixel indices and pixelGroup safely
      pixelIndex <- which(harvested_vals)
      pixelGroup <- terra::values(sim$pixelGroupMap)[harvested_vals]
      
      # Create a table of of harvested pixels
      harvestIndex <- data.table(
        year = as.integer(time(sim)),
        pixelGroup = pixelGroup,
        pixelIndex =  pixelIndex 
      )
      
      harvestIndex <- harvestIndex[, .SD[1], by = .(year, pixelIndex)]

      # Merge cohort data and append to harvestSummary; only the cohorts that are cut
      cdCut <- timberSupply::cutCohorts(sim$cohortData, sim$pixelGroupMap, sim$speciesHarvestMaps,
                          P(sim)$minAgesToHarvest)
      cutThisYear <- merge(
        harvestIndex,
        cdCut,
        by = c("pixelGroup", "pixelIndex")
      )
      sim$harvestSummary <- rbind(sim$harvestSummary, cutThisYear, fill = TRUE)
      # Add planningArea for each harvested pixel
      planningArea_vals <- terra::values(sim$planningArea)
      sim$harvestSummary[, planningArea := planningArea_vals[pixelIndex]]
      if (isTRUE(P(sim)$writeDisturbanceTable)) {
        if (length(P(sim)$harvestPrescription) != 1L)
          stop("harvestPrescription must be a single string (or NA_character_)")
        planned <- data.table(
          year = rep(as.integer(time(sim)), nrow(cutThisYear)),
          pixelIndex = as.integer(cutThisYear$pixelIndex),
          speciesCode = as.character(cutThisYear$speciesCode),
          ageMin = as.integer(cutThisYear$age),
          ageMax = as.integer(cutThisYear$age),
          severity = 1,
          severityBasis = "biomass",
          type = P(sim)$harvestType,
          source = "simpleHarvestPlanning",
          stage = "planned",
          prescription = as.character(P(sim)$harvestPrescription)
        )
        sim$disturbanceTable <- if (is.null(sim$disturbanceTable)) planned else
          rbind(sim$disturbanceTable, planned, fill = TRUE)
      }
      # Schedule next harvest event
      sim <- scheduleEvent(sim, time(sim) + 1, "simpleHarvestPlanning", "harvest",
                           eventPriority = P(sim)$harvestPriority)
      
    },
    
    warning(paste("Undefined event type: '",
                  current(sim)[1, "eventType", with = FALSE],
                  "' in module '",
                  current(sim)[1, "moduleName", with = FALSE], "'", sep = ""))
  )
  return(invisible(sim))
}

Init <- function(sim) {
  # the empty harvest maps; without a grid yet, the first harvest makes them (lateGridInputs())
  if (!is.null(sim$rasterToMatch)) sim <- emptyHarvestMaps(sim)
  # Initialize harvest summary table
  if (is.null(sim$harvestSummary)) {
    sim$harvestSummary <- data.table(
      year = integer(0),
      pixelIndex = integer(0),
      pixelGroup = integer(0),
      speciesCode = factor(),
      age = integer(0),
      B = integer(0)
    )
  }
  # Initialize storage for detailed harvest statistics
  if (is.null(sim$harvestStats)) {
    sim$harvestStats <- data.table(
      year = integer(), # simulation year
      planningArea = integer(), # planningArea ID
      speciesCode = character(), # species code
      maxCutSize = numeric(), # max patch size
      minCuts = numeric(), # number of seeds
      observedHarvest_sp = numeric(), # number of harvested pixels
      expectedHarvest_sp = numeric(), # number of expected harvested pixels
      nPix = numeric(), # target number of pixels to harvest
      nAvailable = numeric(), # length of available pixels for harvesting
      targetUsed = numeric(), # 
      pixelIndex = list(), # harvested pixel indices
      pixelGroup = list(), # pixelGroup values of harvested pixels
      pix_sp = list(), # all candidate pixels before selection
      initialCuts = list() # seed pixels used in spread
    )
  }
  # Initialize once at start
  if (is.null(sim$harvestPerformance)) sim$harvestPerformance <- list()
  
  return(invisible(sim))
}

harvestSpreadInputs <- function(pixelGroupMap,
                                cohortData,
                                thlb,
                                planningArea,
                                spreadProb,
                                maxCutSize,
                                minAgesToHarvest,
                                target,
                                year, 
                                verbose,
                                standInventory = NULL,
                                minAgeFloor = NULL,
                                cellArea = NULL,
                                strataOnly = FALSE,
                                pixelQuota = NULL) {
  # harvestAreaTarget only (all three NULL/FALSE otherwise): cellArea, the true area (ha) of every
  # cell; strataOnly = TRUE returns the strata table (planningArea, speciesCode, ht, nAvailable,
  # availArea) instead of cutting; pixelQuota, a data.table(planningArea, speciesCode, quota_ha,
  # nPix), sets each stratum's cut: nPix (in place of ceiling(target x available)) sets the patches
  # seeded first, then patches are added or trimmed until the cut's true area is closest to
  # quota_ha (fillAreaQuota()).
  strata <- data.table()
  
  # Initialize outputs
  rstCurrentHarvest  <- terra::rast(pixelGroupMap)
  rstCurrentHarvest[] <- 0
  
  thlb <- terra::mask(thlb, pixelGroupMap)
  
  speciesHarvestMaps <- list()
  harvestStats <- data.table()
  
  # Biomass-weighted age per pixelGroup (not needed when a standInventory gives the stand ages)
  if (is.null(standInventory)) {
    cohortData <- copy(cohortData)
    cohortData[, maxB :=  max(B), .(pixelGroup)]
    standAges <- cohortData[, BweightedAge := sum(B * age) / sum(B), by = .(pixelGroup)]
    standAges <- standAges[B == maxB,]
    
    
    #safety-catch in case maxB is tied between two species
    standAges[, N := .N, .(pixelGroup)]
    if (any(standAges$N > 1)) {
      standAges[, foo := runif(nrow(standAges))]
      standAges[, maxfoo := max(foo), .(pixelGroup)]
      standAges <- standAges[foo == maxfoo]
      standAges[, c("foo", "maxfoo", "maxB") := NULL]
    }
  }
  
  # Prepare pixel information
  pgVals <- terra::values(pixelGroupMap)[,1]
  thlbVals <- terra::values(thlb)[,1]
  
  pixID <- data.table(pixelGroup = pgVals,
                      pixelIndex = seq_len(ncell(pixelGroupMap)),
                      thlb = thlbVals)
  pixID <- na.omit(pixID)
  pixID <- pixID[thlb == 1]
  
  # Compute biomass-weighted age per pixelGroup
  if (is.null(standInventory)) {
    landStats <- standAges[pixID, on = "pixelGroup"]
  } else {
    # stand age and leading species from the inventory: the columns used below, by pixel, in
    # pixelIndex order; pixels with NA age, or not in the inventory, cannot be cut
    landStats <- landStatsFromInventory(standInventory, pixID)
  }
  
  # Age filtering 
  if (is.null(minAgeFloor)) {
    tooYoungPixels <- landStats[BweightedAge < minAgesToHarvest, pixelIndex]
  } else {
    # also younger than the pixel's own minimum age (minAge constraints), where it has one
    floorAge <- minAgeFloor[landStats$pixelIndex]
    tooYoung <- landStats$BweightedAge < minAgesToHarvest |
      (!is.na(floorAge) & landStats$BweightedAge < floorAge)
    tooYoungPixels <- landStats[tooYoung %in% TRUE, pixelIndex]
  }
  tooyoungPixelGroups <- as.vector(pixelGroupMap)[tooYoungPixels]
  
  # Keep only eligible pixels
  landStats <- landStats[BweightedAge >= minAgesToHarvest]
  if (!is.null(minAgeFloor)) landStats <- landStats[!pixelIndex %in% tooYoungPixels]
  landStats[, planningArea := terra::values(planningArea)[pixelIndex]]
  landStats <- landStats[!is.na(pixelIndex)]
  
  landStats[pixelIndex %in% tooYoungPixels]
  
  # Harvestable areas raster
  harvestableAreas <- terra::rast(thlb)
  harvestableAreas[] <- 0
  harvestableAreas[landStats$pixelIndex] <- spreadProb
  harvestableAreas[is.na(harvestableAreas)] <- 0
  
  # Harvest loop: planningAreas -> species
  uniquePlanningAreas <- sort(unique(na.omit(terra::values(planningArea))))
  uniquePlanningAreaChar <- as.character(uniquePlanningAreas)
  
  # Make sure target has names
  if (is.null(names(target))) names(target) <- as.character(seq_along(target))
  
  missingPlanningAreas <- setdiff(uniquePlanningAreaChar, names(target))
  if (length(missingPlanningAreas) > 0) stop("Missing harvest targets: ", paste(missingPlanningAreas, collapse = ", "))
  
  extraTargets <- setdiff(names(target), uniquePlanningAreaChar)
  if (length(extraTargets) > 0) warning("Extra targets provided: ", paste(extraTargets, collapse = ", "))
  
  for (b in uniquePlanningAreas) {
    
    pixelsInPlanningArea <- landStats[planningArea == b, pixelIndex]
    ht_planningArea <- target[[as.character(b)]]
    if (length(pixelsInPlanningArea) == 0 || is.null(ht_planningArea)) next
    
    species_in_planningArea <- unique(as.character(
      landStats[pixelIndex %in% pixelsInPlanningArea, speciesCode]))
    species_in_planningArea <- species_in_planningArea[!is.na(species_in_planningArea)]
    
    for (sp in species_in_planningArea) {
      if (is.list(ht_planningArea)) {
        ht <- ht_planningArea[[sp]]           # species-specific
        if (is.null(ht)) ht <- ht_planningArea$default
      } else {
        ht <- ht_planningArea
      }
      ht <- suppressWarnings(as.numeric(unlist(ht)))[1]
      if (length(ht) == 0 || is.na(ht) || ht <= 0) next
      
      # Pixels for this species
      pix_sp <- unique(landStats[pixelIndex %in% pixelsInPlanningArea & speciesCode %in% sp, pixelIndex])
      pix_sp <- pix_sp[!is.na(pix_sp)]
      if (length(pix_sp) == 0) next
      
      # Number of pixels to harvest
      # Remove already harvested pixels from consideration
      availablePixels <- pix_sp
      availablePixels <- availablePixels[!availablePixels %in% tooYoungPixels]
      nAvailable <- length(availablePixels)
      if (length(availablePixels) == 0) next
      
      if (strataOnly) {
        strata <- rbind(strata, data.table(planningArea = b, speciesCode = sp, ht = ht,
                                           nAvailable = nAvailable,
                                           availArea = sum(cellArea[availablePixels])))
        next
      }

      # Target pixels
      nPix <- if (is.null(pixelQuota)) ceiling(ht * nAvailable) else
        sum(pixelQuota[planningArea == b & speciesCode == sp]$nPix)
      if (nPix == 0) next
      
      minCuts <- ceiling(nPix / maxCutSize)         # minimum number of patches
      maxHarvest <- minCuts * maxCutSize            # theoretical maximum harvest
      
      feasibleMax <- min(maxHarvest, nAvailable)    # cannot exceed available pixels
      
      # Seed pixels for spread
      # sample.int: sample() of a single pixel index would sample from 1:index
      initialCuts <- availablePixels[sample.int(nAvailable, size = minCuts)]
      
      # Remove too-young pixels
      initialCuts <- initialCuts[!initialCuts %in% tooYoungPixels]
      initialCuts <- initialCuts[!is.na(initialCuts)]
      if (length(initialCuts) == 0) next
      
      # Make too-young pixels unavailable in raster
      harvestableAreas[tooYoungPixels] <- 0
      harvestableAreasWithSp <- harvestableAreas
      
      #unavailable <- setdiff(1:ncell(harvestableAreas), pix_sp)
      unavailable <- which(!1:ncell(harvestableAreas) %in% pix_sp)
      harvestableAreasWithSp[unavailable] <- 0
      
      # Now run the spread algorithm safely
      iteration <- spread2(
        landscape = harvestableAreasWithSp,
        start = initialCuts,
        asRaster = FALSE,
        spreadProb = harvestableAreasWithSp,
        maxSize = maxCutSize
      )
      
      if (!is.null(pixelQuota))
        iteration <- fillAreaQuota(iteration, sum(pixelQuota[planningArea == b & speciesCode == sp]$quota_ha),
                                   cellArea, harvestableAreasWithSp, availablePixels, maxCutSize)
      if (nrow(iteration) == 0) next
      
      totalCut <- nrow(iteration)
      
      # Update rasters
      rstCurrentHarvest[iteration$pixels] <- 1
      harvestableAreas[iteration$pixels] <- 0
      
      illegalHarvest <- terra::values(rstCurrentHarvest) %in% tooYoungPixels
      
      if (any(iteration$pixels %in% tooYoungPixels)) {
        message("WARNING: Some too-young pixels were harvested!\n")
      }
      
      # Update species-specific harvest maps
      spHarvest <- terra::rast(pixelGroupMap)
      spHarvest[] <- 0
      spHarvest[iteration$pixels] <- 1
      speciesHarvestMaps[[sp]] <- if (is.null(speciesHarvestMaps[[sp]])) spHarvest else speciesHarvestMaps[[sp]] + spHarvest
      
      # Verbose live printing
      totalPixForSpecies <- sum(landStats[pixelIndex %in% pixelsInPlanningArea, speciesCode] == sp)
      availablePixels <- pix_sp
      nAvailable <- length(availablePixels)
      
      # Demand (species-level, planning area-level)
      expectedHarvest_sp <- nPix
      
      # Spatial feasibility (diagnostic only)
      maxFeasiblePixels <- feasibleMax
      
      # Observed
      observedHarvest_sp <- totalCut
      
      # Discrepancy vs demand
      discrepancy_sp <- observedHarvest_sp - expectedHarvest_sp
      
      status_sp <- if (discrepancy_sp > 0) {
        "Over"
      } else if (discrepancy_sp < 0) {
        "Under"
      } else {
        "OK"
      }
      
      reason_sp <- if (status_sp == "Under") {
        if (expectedHarvest_sp > maxFeasiblePixels) {
          "Demand exceeds spatial feasibility"
        } else {
          "Spatial / stochastic limitation"
        }
      } else ""
      if (verbose) {
        message(sprintf(
          "Year %d | planningArea %s | Species %s | Obs %d | Exp %d | MaxFeas %d | %s",
          year, b, sp, observedHarvest_sp, expectedHarvest_sp, maxFeasiblePixels, status_sp
        ))
        flush.console()
      }
      
      # Update harvestStats table
      harvestStats <- rbind(
        harvestStats,
        data.table(
          year = year,
          planningArea = b,
          speciesCode = sp,
          maxCutSize = maxCutSize,
          minCuts = minCuts,
          observedHarvest_sp = totalCut,
          expectedHarvest_sp = expectedHarvest_sp,
          nAvailable = nAvailable,
          targetUsed = ht,
          nPix = nPix,
          pixelIndex = list(iteration$pixels),
          pixelGroup = list(pgVals[iteration$pixels]),
          pix_sp = list(pix_sp),
          initialCuts = list(initialCuts)
        )
      )
    } # end species loop
  } # end block loop
  if (strataOnly) {
    if (!nrow(strata))
      strata <- data.table(planningArea = integer(), speciesCode = character(), ht = numeric(),
                           nAvailable = integer(), availArea = numeric())
    return(strata)
  }

  # nothing was cut (e.g. a target of 0, or nothing old enough): no diagnostics to compute
  if (NROW(harvestStats) == 0) {
    return(list(rstCurrentHarvest = rstCurrentHarvest, speciesHarvestMaps = speciesHarvestMaps,
                harvestStats = harvestStats, harvestPerformance = list()))
  }

  # Harvest performance diagnostics (PIXEL-BASED, LANDIS-CONSISTENT)
  # Ensure harvestStats is a data.table
  setDT(harvestStats)
  
  # Species-level comparison
  speciesComparison <- copy(harvestStats)
  
  speciesComparison[, discrepancy := observedHarvest_sp - expectedHarvest_sp]
  speciesComparison[, ratio_raw := fifelse(expectedHarvest_sp > 0,
                                           observedHarvest_sp / expectedHarvest_sp,
                                           NA_real_)]
  speciesComparison[, ratio := round(ratio_raw, 2)]
  speciesComparison[, status := fifelse(
    observedHarvest_sp == expectedHarvest_sp, "OK",
    fifelse(
      observedHarvest_sp < expectedHarvest_sp,
      "Under",
      "Over"
    )
  )]
  
  # planningArea-level summary
  planningAreaComparison <- speciesComparison[, .(
    observedHarvest = sum(observedHarvest_sp),
    expectedHarvest = sum(expectedHarvest_sp)
  ), by = .(year, planningArea)]
  
  planningAreaComparison[, discrepancy := observedHarvest - expectedHarvest]
  planningAreaComparison[, ratio := round(fifelse(expectedHarvest > 0,
                                                  observedHarvest / expectedHarvest,
                                                  NA_real_), 2)]
  planningAreaComparison[, status := fifelse(
    observedHarvest == expectedHarvest, "OK",
    fifelse(observedHarvest < expectedHarvest, "Under", "Over")
  )]
  
  # Create final harvestPerformance list
  harvestPerformance <- list(
    planningAreaYear = planningAreaComparison,           # planningArea/year summary
    species   = speciesComparison[, .(year, planningArea, speciesCode, expectedHarvest_sp, observedHarvest_sp, targetUsed, ratio, status)],
    observed  = harvestStats[, .(year, planningArea, speciesCode, observedHarvest_sp)],
    demand    = harvestStats[, .(year, planningArea, speciesCode, expectedHarvest_sp, targetUsed)]
  )
  
  # Return all results
  return(list(
    rstCurrentHarvest  = rstCurrentHarvest,
    speciesHarvestMaps = speciesHarvestMaps,
    harvestStats       = harvestStats,
    harvestPerformance = harvestPerformance
  ))
}

# landStats (pixelGroup, speciesCode, BweightedAge, pixelIndex, thlb) from a standInventory:
# standID as pixelGroup, leadingSpecies as speciesCode, age as BweightedAge, for the pixels of
# pixID (thlb pixels, in pixelIndex order). Rows with NA age are dropped.
landStatsFromInventory <- function(standInventory, pixID) {
  needed <- c("pixelIndex", "standID", "age", "leadingSpecies")
  missingCols <- setdiff(needed, names(standInventory))
  if (length(missingCols))
    stop("standInventory is missing column(s): ", paste(missingCols, collapse = ", "))
  inv <- data.table(pixelIndex = as.integer(standInventory$pixelIndex),
                    invPixelGroup = as.integer(standInventory$standID),
                    speciesCode = as.character(standInventory$leadingSpecies),
                    BweightedAge = as.numeric(standInventory$age))
  if (anyDuplicated(inv$pixelIndex)) stop("standInventory has duplicate pixelIndex values")
  inv <- inv[!is.na(BweightedAge)]
  landStats <- inv[pixID, on = "pixelIndex", nomatch = NULL]
  landStats[, pixelGroup := invPixelGroup][, invPixelGroup := NULL]
  setcolorder(landStats, c("pixelGroup", "speciesCode", "BweightedAge", "pixelIndex", "thlb"))
  landStats[]
}

# One year's harvest from the separate harvests of each rotation age (disjoint pixels).
# The next plotSummary before end(sim), which has its own
scheduleSummary <- function(sim, nextTime) {
  if (isTRUE(nextTime < end(sim)))
    sim <- scheduleEvent(sim, nextTime, "simpleHarvestPlanning", "plotSummary", eventPriority = .last())
  sim
}

combineHarvestSpread <- function(harvestSpread, template) {
  if (length(harvestSpread) == 1) return(harvestSpread[[1]])
  rst <- terra::rast(template)
  rst[] <- 0
  speciesHarvestMaps <- list()
  for (hs in harvestSpread) {
    rst <- rst + hs$rstCurrentHarvest
    for (sp in names(hs$speciesHarvestMaps))
      speciesHarvestMaps[[sp]] <- if (is.null(speciesHarvestMaps[[sp]])) hs$speciesHarvestMaps[[sp]] else
        speciesHarvestMaps[[sp]] + hs$speciesHarvestMaps[[sp]]
  }
  perf <- lapply(harvestSpread, `[[`, "harvestPerformance")
  perf <- perf[lengths(perf) > 0]
  list(rstCurrentHarvest = rst,
       speciesHarvestMaps = speciesHarvestMaps,
       harvestStats = rbindlist(lapply(harvestSpread, `[[`, "harvestStats"), fill = TRUE),
       harvestPerformance = if (length(perf)) setNames(lapply(names(perf[[1]]), function(nm)
         rbindlist(lapply(perf, `[[`, nm))), names(perf[[1]])) else list())
}

# Time series for the summary plots. B is g/m2 per pixel, so tonnes = B x pixelArea (m2) / 1e6.
# Returns a list of data.tables: aac (year, planningArea, what, t), species (year, speciesCode, t),
# area (year, what, ha) and age (year, mean, q10, q90 of the age of the cohorts cut, B-weighted mean).
harvestTimeSeries <- function(harvestSummary, hanzlikStats, harvestStats, pixelArea) {
  toT <- pixelArea / 1e6
  hs <- as.data.table(harvestSummary)
  if (NROW(hs)) hs[, B := as.numeric(B)]  # integer sums overflow on large landscapes
  cut <- if (NROW(hs)) hs[, list(t = sum(B, na.rm = TRUE) * toT), by = c("year", "planningArea")] else NULL
  aac <- if (NROW(hanzlikStats)) as.data.table(hanzlikStats)[, list(t = sum(AAC) * toT),
                                                              by = c("year", "planningArea")] else NULL
  aac <- rbind(if (!is.null(aac)) aac[, what := "AAC (Hanzlik)"],
               if (!is.null(cut)) cut[, what := "Harvested"])
  species <- if (NROW(hs)) hs[, list(t = sum(B, na.rm = TRUE) * toT),
                              by = list(year, speciesCode = as.character(speciesCode))] else NULL
  area <- if (NROW(harvestStats))
    data.table::melt(as.data.table(harvestStats)[, list(Expected = sum(expectedHarvest_sp) * pixelArea / 1e4,
                                                        Harvested = sum(observedHarvest_sp) * pixelArea / 1e4),
                                                 by = "year"],
                     id.vars = "year", variable.name = "what", value.name = "ha") else NULL
  age <- if (NROW(hs)) hs[, list(mean = sum(age * B) / sum(B), q10 = stats::quantile(age, 0.1),
                                 q90 = stats::quantile(age, 0.9)), by = "year"] else NULL
  list(aac = aac, species = species, area = area, age = age)
}

plotHarvestAAC <- function(dt) {
  gg <- ggplot2::ggplot(dt, ggplot2::aes(year, t, colour = what)) +
    ggplot2::geom_line() +
    ggplot2::labs(x = "Year", y = "Aboveground biomass (t)", colour = NULL,
                  title = "Annual allowable cut and harvest") +
    ggplot2::theme_bw()
  if (data.table::uniqueN(dt$planningArea) > 1)
    gg <- gg + ggplot2::facet_wrap(~ planningArea, labeller = ggplot2::label_both)
  gg
}

plotHarvestSpecies <- function(dt, cols = NULL) {
  gg <- ggplot2::ggplot(dt, ggplot2::aes(year, t, fill = speciesCode)) +
    ggplot2::geom_area() +
    ggplot2::labs(x = "Year", y = "Aboveground biomass harvested (t)", fill = "Species",
                  title = "Harvested biomass by species") +
    ggplot2::theme_bw()
  if (!is.null(cols)) gg <- gg + ggplot2::scale_fill_manual(values = cols)
  gg
}

plotHarvestArea <- function(dt) {
  ggplot2::ggplot(dt, ggplot2::aes(year, ha, colour = what)) +
    ggplot2::geom_line() +
    ggplot2::labs(x = "Year", y = "Area (ha)", colour = NULL, title = "Area harvested") +
    ggplot2::theme_bw()
}

plotHarvestAge <- function(dt) {
  ggplot2::ggplot(dt, ggplot2::aes(year, mean)) +
    ggplot2::geom_ribbon(ggplot2::aes(ymin = q10, ymax = q90), alpha = 0.3) +
    ggplot2::geom_line() +
    ggplot2::labs(x = "Year", y = "Age (years)",
                  title = "Age of harvested cohorts", subtitle = "Biomass-weighted mean; band: 10-90%") +
    ggplot2::theme_bw()
}

# Default planningArea: the study area (the non-NA pixels of rasterToMatch) split into nAreas
# areas of about equal size, numbered 1..nAreas. Built from rasterToMatch, not thlb, because thlb
# may come from another module's init (thlbBC), after every .inputObjects has run; harvest is
# kept on the thlb elsewhere.
defaultPlanningArea <- function(rasterToMatch, nAreas) {
  planningArea <- terra::rast(rasterToMatch, nlyrs = 1)
  planningArea[] <- NA_real_
  validPixels <- which(!is.na(terra::values(rasterToMatch)[, 1]))
  perArea <- floor(length(validPixels) / nAreas)
  for (i in seq_len(nAreas)) {
    last <- if (i < nAreas) i * perArea else length(validPixels)
    planningArea[validPixels[((i - 1) * perArea + 1):last]] <- i
  }
  planningArea
}

# rstCurrentHarvest and cumulativeHarvestMap with nothing harvested, where absent
emptyHarvestMaps <- function(sim) {
  for (map in c("rstCurrentHarvest", "cumulativeHarvestMap")) {
    if (is.null(sim[[map]])) {
      empty <- sim$rasterToMatch
      empty[] <- 0   # 0 = not harvested yet
      sim[[map]] <- empty
    }
  }
  sim
}

# A year without any tree: the harvest maps say nothing was cut
noHarvest <- function(sim) {
  message("simpleHarvestPlanning: no trees in this study area in ", time(sim), "; nothing to harvest")
  sim$rstCurrentHarvest <- terra::rast(sim$pixelGroupMap)
  sim$rstCurrentHarvest[] <- 0
  sim$speciesHarvestMaps <- list()
  sim$timeSinceHarvest <- sim$timeSinceHarvest + 1
  sim
}

# At the first harvest, makes the inputs that no module or user has supplied by then: every module's init
# has run, so what is still NULL is missing. Does nothing when .inputObjects could make them, as it can
# whenever rasterToMatch is supplied by the user.
lateGridInputs <- function(sim) {
  if (isTRUE(mod$gridInputsChecked)) return(sim)
  if (is.null(sim$rasterToMatch))
    stop("simpleHarvestPlanning: no module has made `rasterToMatch` by the first harvest (", time(sim), ")",
         call. = FALSE)
  gridObjects <- c("thlb", "harvestTarget", "planningArea", "timeSinceHarvest")
  if (any(vapply(gridObjects, function(object) is.null(sim[[object]]), logical(1))))
    sim <- gridInputs(sim, function(object) is.null(sim[[object]]))
  sim <- emptyHarvestMaps(sim)
  mod$gridInputsChecked <- TRUE
  sim
}

.inputObjects <- function(sim) {
  
  message(currentModule(sim), ": using dataPath '", asPath(inputPath(sim), 1), "'.")
  
  # rasterToMatch mandatory (stop if missing)
  if (!suppliedElsewhere("rasterToMatch", sim)) {
    stop("rasterToMatch must be supplied")
  }
  # Another module's init makes the grid (e.g. fireSense_ELFs), so it does not exist yet, nor can anything
  # on it: the first harvest, after every module's init, makes what is still missing then.
  if (is.null(sim$rasterToMatch)) {
    message(currentModule(sim), ": rasterToMatch is not made yet; inputs still missing at the first harvest ",
            "are made then.")
    return(sim)
  }
  
  if (!suppliedElsewhere("cohortData", sim)) {
    sim$cohortData <- data.table::data.table(
      pixelGroup = 1L,
      speciesCode = factor("dummySpecies"),
      age = 10L,
      B = 100L
    )
  }
  
  # pixelGroupMap dummy from rasterToMatch
  if (!suppliedElsewhere("pixelGroupMap", sim)) {
    sim$pixelGroupMap <- sim$rasterToMatch
    vals <- terra::values(sim$pixelGroupMap)
    vals[!is.na(vals)] <- 1L
    terra::values(sim$pixelGroupMap) <- vals
    message("pixelGroupMap initialized from rasterToMatch.")
  }
  
  gridInputs(sim, function(object) !suppliedElsewhere(object, sim))
}

# Defaults for the inputs on the study grid (thlb, harvestTarget, planningArea, timeSinceHarvest), for those
# `isMissing(<object name>)` is TRUE of. Needs sim$rasterToMatch. Called from .inputObjects when the grid is
# there, else from the first harvest (lateGridInputs()).
gridInputs <- function(sim, isMissing) {
  cacheTags <- c(currentModule(sim), "otherFunctions:.inputObjects")
  dPath <- asPath(inputPath(sim), 1)

  # thlb build from other layers if missing
  if (isMissing("thlb")) {
    dem <- prepInputs(
      url = "https://drive.google.com/file/d/14puAtns8oTZDtvWzpQ6_FgK4MbozGZFK/view?usp",
      targetFile = "gtopo30Canada.tif",
      destinationPath = dPath,
      fun = "terra::rast",
      overwrite = FALSE,
      to = sim$rasterToMatch,
      userTags = c(cacheTags, "dem")
    )
    # Managed Forests of Canada #get map of forest management (2020) #values are 11 - long-term tenure, 
    # 12 - short-term tenure, 13 other, 20 Protected aras, #31 Federal reserve, 32 Indian Reserve, 33 Restricted,
    # 40 -Treaty and Settlement, 50 Private forests #100 is water #no harvest on 100 (water), 32 (indian reserve),
    #harvest on 11, 12, and 50
    
    # Load ManagedForest safely
    ManagedForest <- prepInputs(url = paste0("https://drive.google.com/file/d",
                                             "/1W2EiRtHj_81ZyKk5opqMkRqCA1tRMMvB/view?usp=share_link"),
                                fun = "terra::rast",
                                to = sim$rasterToMatch,
                                method = "near",
                                destinationPath = dPath,
                                targetFile = "Canada_MFv2017.tif")
    
    # Raster to match
    # ensure terra raster objects
    rtm <- sim$rasterToMatch
    if (!inherits(rtm, "SpatRaster")) rtm <- terra::rast(rtm)
    
    rtm[!is.na(rtm)] <- 1
    
    # Keep only classes 11, 12, 50
    thlb <- terra::mask(x = rtm, mask = ManagedForest, maskvalues = c(11,12,50), inverse = TRUE)

    # and below 2000 m
    thlb[dem >= 2000] <- NA
    
    sim$thlb <- thlb
  }
  
  if (isMissing("harvestTarget")) {
    sim$harvestTarget <- list("1" = 0.01)
  }
  
  if (isMissing("planningArea")) {
    sim$planningArea <- defaultPlanningArea(sim$rasterToMatch, length(sim$harvestTarget))
  }
  
  #check if number of planningAreas matches those in harvestTargets
  if (!global(sim$planningArea, "max", na.rm = TRUE)[[1]] == length(sim$harvestTarget)) {
    stop("There is a mismatch between sim$planningArea and the areas defined in sim$harvestTargets")
  }
  
  # Initialize timeSinceHarvest if missing
  if (isMissing("timeSinceHarvest")) {
    sim$timeSinceHarvest <- rast(sim$rasterToMatch)
    values(sim$timeSinceHarvest) <- NA   # NA = never harvested
  }

  return(sim)
}