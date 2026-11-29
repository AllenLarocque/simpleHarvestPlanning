## Harvest constraints (zones + rules) to the `spatialConstraints` format and a per-pixel
## minimum harvest age.
##
## `harvestConstraints` is a list with `zones`, a multi-layer SpatRaster (one named layer per
## zone, 1 inside, NA outside; NULL when there are no rules) and `rules`, a data.table with one
## row per rule: ruleID, zoneLayer, type, category, minAge, maxShare, belowAge, rotationAge,
## source (other columns allowed). The module reads it by column name and checks it only
## lightly.

## The rule types this module can apply, and the parameter columns each one needs.
supportedConstraintTypes <- function() {
  list(noHarvest = character(0), minAge = "minAge", rotation = "rotationAge",
       maxShareBelowAge = c("maxShare", "belowAge"))
}

#' Planning inputs from harvest constraints
#'
#' @param harvestConstraints `list(zones, rules)`, see above.
#' @param template `SpatRaster` whose geometry the zones must match.
#' @param skipUnsupported Logical. A rule of a type other than `noHarvest`, `minAge`,
#'   `rotation` or `maxShareBelowAge` stops, naming the type(s) and rule(s); if `TRUE` those
#'   rules are dropped with a warning instead (a zone left with no rule is ignored).
#' @return A list:
#'   - `rotationLayers`: a `SpatRaster` in the `spatialConstraints` format: one layer per zone,
#'     holding the zone's rotation age inside it, 0 outside (and inside a zone whose rules set
#'     no rotation), and NA inside a zone where harvest is forbidden. A zone's rotation is the
#'     largest of its rules' rotations: `noHarvest` gives NA (and wins), `rotation` gives
#'     `rotationAge`, `maxShareBelowAge` gives `belowAge / maxShare`; `minAge` sets no rotation.
#'     NULL when there are no rules.
#'   - `minAgeFloor`: a numeric vector, one value per cell of `template`: the largest `minAge`
#'     of the `minAge` zones covering the cell (NA where none does). A pixel younger than its
#'     floor is not harvested. NULL when there is no `minAge` rule.
constraintsToPlanningInputs <- function(harvestConstraints, template, skipUnsupported = FALSE) {
  if (!is.list(harvestConstraints) || !"rules" %in% names(harvestConstraints))
    stop("harvestConstraints must be a list with elements zones and rules")
  none <- list(rotationLayers = NULL, minAgeFloor = NULL)
  rules <- harvestConstraints$rules
  if (is.null(rules) || NROW(rules) == 0L) return(none)
  rules <- data.table::copy(data.table::as.data.table(rules))
  missingCols <- setdiff(c("ruleID", "zoneLayer", "type"), names(rules))
  if (length(missingCols))
    stop("harvestConstraints$rules is missing column(s): ", paste(missingCols, collapse = ", "))
  # factors would be matched by their integer codes below
  for (col in c("ruleID", "zoneLayer", "type"))
    data.table::set(rules, j = col, value = as.character(rules[[col]]))

  supported <- supportedConstraintTypes()
  unsupported <- !rules$type %in% names(supported)
  if (any(unsupported)) {
    msg <- paste0("harvestConstraints: rule type(s) not supported by simpleHarvestPlanning: ",
                  paste(unique(rules$type[unsupported]), collapse = ", "), " (rule(s) ",
                  paste(rules$ruleID[unsupported], collapse = ", "), "). Supported types: ",
                  paste(names(supported), collapse = ", "), ".")
    if (!isTRUE(skipUnsupported))
      stop(msg, " Set skipUnsupportedConstraints = TRUE to ignore them.")
    warning(msg, " These rules are ignored.", call. = FALSE)
    rules <- rules[!unsupported]
    if (nrow(rules) == 0L) return(none)
  }

  zones <- harvestConstraints$zones
  if (!inherits(zones, "SpatRaster"))
    stop("harvestConstraints$zones must be a SpatRaster when there are rules")
  dupLayers <- unique(names(zones)[duplicated(names(zones))])
  if (length(dupLayers))
    stop("harvestConstraints$zones has duplicate layer name(s): ", paste(dupLayers, collapse = ", "))
  noLayer <- setdiff(rules$zoneLayer, names(zones))
  if (length(noLayer))
    stop("harvestConstraints: rule(s) name zone layer(s) not in zones: ",
         paste(noLayer, collapse = ", "))
  if (!terra::compareGeom(zones, template, stopOnError = FALSE))
    stop("harvestConstraints$zones geometry (extent, resolution or CRS) differs from the template")

  ## each rule's rotation; NA = no harvest, 0 = sets no rotation (minAge)
  rot <- rep(NA_real_, nrow(rules))
  for (i in seq_len(nrow(rules))) {
    need <- supported[[rules$type[i]]]
    for (p in need) {
      if (!p %in% names(rules) || is.na(rules[[p]][i]))
        stop("harvestConstraints: rule ", rules$ruleID[i], " (", rules$type[i], ") needs column ", p)
      val <- rules[[p]][i]
      ok <- is.numeric(val) && switch(p,
                                      maxShare = val > 0 && val <= 1,
                                      val > 0 && is.finite(val))  # minAge, belowAge, rotationAge
      if (!ok)
        stop("harvestConstraints: rule ", rules$ruleID[i], " (", rules$type[i], "): column ", p,
             if (p == "maxShare") " must be in (0, 1]" else " must be positive and finite",
             ", not ", val)
    }
    rot[i] <- switch(rules$type[i],
                     noHarvest = NA_real_,
                     minAge = 0,
                     rotation = rules$rotationAge[i],
                     maxShareBelowAge = rules$belowAge[i] / rules$maxShare[i])
  }

  inZone <- function(zn) !is.na(terra::values(zones[[zn]])[, 1])
  zoneNames <- unique(rules$zoneLayer)
  layers <- lapply(zoneNames, function(zn) {
    r <- rot[rules$zoneLayer == zn]
    zoneRot <- if (anyNA(r)) NA_real_ else max(r)
    out <- terra::rast(template, nlyrs = 1)
    out[] <- ifelse(inZone(zn), zoneRot, 0)
    out
  })
  layers <- terra::rast(layers)
  names(layers) <- zoneNames

  ## per-pixel floor: the largest minAge of the zones covering the pixel
  minAgeFloor <- NULL
  isMin <- which(rules$type == "minAge")
  if (length(isMin)) {
    minAgeFloor <- rep(NA_real_, terra::ncell(template))
    for (i in isMin) {
      cells <- inZone(rules$zoneLayer[i])
      minAgeFloor[cells] <- pmax(minAgeFloor[cells], rules$minAge[i], na.rm = TRUE)
    }
  }
  list(rotationLayers = layers, minAgeFloor = minAgeFloor)
}

#' Rotation-age layers from harvest constraints
#'
#' The `rotationLayers` part of `constraintsToPlanningInputs()`.
#' @inheritParams constraintsToPlanningInputs
#' @return A `SpatRaster` in the `spatialConstraints` format, or NULL when there are no rules.
rotationLayersFromConstraints <- function(harvestConstraints, template, skipUnsupported = FALSE) {
  constraintsToPlanningInputs(harvestConstraints, template, skipUnsupported)$rotationLayers
}
