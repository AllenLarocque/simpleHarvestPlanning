## harvestAreaTarget: the year's area shared among the strata, and each stratum's pixels cut.

## areaTargetQuotas(): shares `areaTarget` (ha) among the strata in proportion to the area each
## would cut at its own target, ht x availArea, none more than its available area: stratum i gets
## availArea_i x min(1, f x ht_i), with f such that the total is `areaTarget`. If `areaTarget` is
## at least the total available area, every stratum gets all of it (with a message). nPix is the
## share in pixels of the stratum's mean available cell area, rounded on the running total (never
## above nAvailable): the number of patches seeded first; fillAreaQuota() cuts by area.
## `strata`: data.table(planningArea, speciesCode, ht, nAvailable, availArea, ...); returns it with
## columns quota_ha and nPix.
areaTargetQuotas <- function(strata, areaTarget, year = NA) {
  strata <- copy(strata)
  strata <- strata[ht > 0 & nAvailable > 0]
  if (!nrow(strata)) return(strata[, `:=`(quota_ha = numeric(), nPix = integer())])
  strata[, ht := pmin(ht, 1)]  # a share above 1 of the available pixels is all of them
  total <- sum(strata$availArea)
  if (areaTarget >= total) {
    message("simpleHarvestPlanning: year ", year, ": harvestAreaTarget ", round(areaTarget),
            " ha is at least the available area, ", round(total), " ha; cutting all of it")
    strata[, quota_ha := availArea]
  } else {
    cutAt <- function(f) sum(strata$availArea * pmin(1, f * strata$ht))
    fMax <- 1 / min(strata$ht)  # every stratum at its whole available area
    f <- stats::uniroot(function(f) cutAt(f) - areaTarget, c(0, fMax), tol = 1e-12 * fMax)$root
    strata[, quota_ha := availArea * pmin(1, f * ht)]
  }
  meanArea <- strata$availArea / strata$nAvailable
  strata[, nPix := pmin(nAvailable, as.integer(diff(c(0, round(cumsum(quota_ha / meanArea))))))]
  strata[]
}

## fillAreaQuota(): the stratum's cut, the pixels whose true area comes closest to `quota_ha` (or
## every available pixel if they have less): the first spread2() patches (`iteration`), then more
## patches seeded at random among the stratum's uncut available pixels until the area reaches
## `quota_ha`, then trimmed, in the order cut, to the number of pixels whose area is closest to it.
## So each stratum is within half a cell of its quota. Returns a data.table with column `pixels`.
fillAreaQuota <- function(iteration, quota_ha, cellArea, landscape, availablePixels, maxCutSize) {
  cut <- unique(iteration$pixels)
  repeat {
    left <- availablePixels[!availablePixels %in% cut]
    got <- sum(cellArea[cut])
    if (got >= quota_ha || !length(left)) break
    land <- landscape
    land[cut] <- 0
    nSeeds <- min(length(left), ceiling((quota_ha - got) / mean(cellArea[left]) / maxCutSize))
    more <- spread2(landscape = land, start = left[sample.int(length(left), size = nSeeds)],
                    asRaster = FALSE, spreadProb = land, maxSize = maxCutSize)
    cut <- c(cut, setdiff(more$pixels, cut))
  }
  cum <- cumsum(cellArea[cut])
  keep <- if (length(cut)) which.min(abs(c(0, cum) - quota_ha)) - 1L else 0L
  data.table(pixels = cut[seq_len(keep)])
}
