## simpleHarvestPlanning

This module is a very simple spatially explicit forest harvest planner made to run alongside LandR. You may supply it with one or more planning areas and harvest targets (species and percentages) or have the module determine harvest targets with the Hanzlik formula. Unless supplied by the user, the module assumes a single planning area covering the entire study area with a harvest target of 0.01 (1%).

Note that this module will only flag cohorts for harvest and will not actually harvest indicated cohorts. Another module must be used to remove the cohorts flagged by this simple module.

### Options to set when running with fireSense

`rasterToMatch` is normally supplied by the user. If another module makes it in its `init`, as `fireSense_ELFs` does, turn on this SpaDES.core option before `simInit()` (its default is `FALSE`):

```r
options(spades.allowInitDuringSimInit = TRUE)
```

`SpaDES.project::optionsBatch()`, which FireSenseTesting uses, sets it in batch and tmux sessions only; in an interactive session such as RStudio, set it yourself. Without it, the module's default inputs (`thlb`, `planningArea`, `timeSinceHarvest`) are prepared before the grid exists, and the run stops with an error such as `no method or default for coercing "NULL" to "SpatRaster"`.

In a study area with no trees at all (an empty `cohortData`, as in fireSense zones 3.2.1, 3.2.4, 3.2.5 and 3.3.2), also set `options(LandR.assertions = FALSE)`, as fireSense runs do. The module then runs and cuts nothing; with the assertions on, LandR stops it at the first harvest.

### List of parameters

Plotting and saving parameters:

-   `.plotInitialTime` - Defines when plotting begins, set to start of simulation by default.

-   `.plotInterval` - Years between harvest maps; 1 (every year) by default.

-   `summaryInterval` - Years between the summary time-series plots, which are also drawn at the end; 10 by default. NA draws them only at the end.

-   `.saveInitialTime` - Defines when saving begins, set to start of simulation by default.

-   `.saveInterval` - Defines saving frequency.

-   `.useCache` - Defines whether or not the entire module should be run with caching. Off by default.

-   `verbose` - Determines level of detail in messaging during simulations, lower detail by default.

Harvest parameters:

-   `starTime` - Defines time step where initial harvest begins, set to start of simulation by default.

-   `minAgesToHarvest` - Defines minimum age trees can be harvested, default is set to 50

-   `maxPathSizeToHarvest` - Defines maximum size for harvestable patches, default is set to 10 pixels

-   `spreadProb` - Defines the spread probability when determining harvest patch size. 

-   `hanzlik` - Determines whether or not the Hanzlik formula is used to define harvest target, set to `FALSE` by default.
