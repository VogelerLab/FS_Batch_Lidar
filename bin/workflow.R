#!/usr/bin/env Rscript
# Author: Daniel Rode


# Given a lidar point cloud collection, process it from beginning to end.


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Configure R
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Set warning messages to display
options(warn=1)


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Import libraries
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Import standard libraries
loadNamespace("parallel")

# Import third-party libraries
loadNamespace("sf")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Path to Rscript executable
RSCRIPT_EXE = file.path(R.home("bin"), "Rscript")
if (.Platform$OS.type == "windows") RSCRIPT_EXE = paste0(RSCRIPT_EXE, ".exe")

# Text printed when user calls this script without proper parameters
HELP_TEXT = "Usage: workflow.R [OPTIONS] SCRIPT_DIR AOI_NAME LAS_DIR DEM_DIR QL
OUT_EPSG_CODE OUT_DIR\n"

# HPC SLURM variables (if they do not exist, the variables will be "")
SLURM_NTASKS = Sys.getenv("SLURM_NTASKS")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Functions
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

run_r_0 = function(script_dir, cmd_args) {
    # Run another R script (that is a part of this workflow) and wait it to
    # finish.

    utility_name = cmd_args[1]
    cmd_args[1] = file.path(script_dir, cmd_args[1])
    cat("|-------------- CALLING", utility_name, "--------------|\n")
    exit_status = system2(
        RSCRIPT_EXE,
        args=cmd_args,
        wait=TRUE
    )
    if (exit_status != 0) {
        stop(paste("System command failed with code", exit_status))
    }
}

crs_valid = function(crs_input) {
    # Check given input to see if it is a valid CRS.

    result = tryCatch({
        suppressWarnings(sf::st_crs(crs_input))
    }, error = function(e) {
        return(NULL)
    })

    # Valid CRS will return an 'sf_crs' object where the user-input isn't NA
    if (!is.null(result) && !is.na(result$input)) {
        return(TRUE)
    }
    return(FALSE)
}

ql_z_err = function(ql) {
    # Output the corresponding point cloud vertical accuracy RMSEz (in meters)
    # for the given lidar quality level.
    #
    # https://www.usgs.gov/3d-elevation-program/topographic-data-quality-levels-qls

    z_err_map = c("0" = 0.05, "1" = 0.1, "2" = 0.1, "3" = 0.2)

    z_err = unname(z_err_map[as.character(ql)])
    if (is.na(z_err)) stop("Unknown QL: ", ql)

    return(z_err)
}


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Parse command line arguments
max_workers = Sys.getenv("FSLIDAR_MAX_WORKERS")
z_conversion = "NONE"

args = commandArgs(trailingOnly=TRUE)
pos_args = character()
counter = 1
while (TRUE) {
    a = args[counter]
    if (is.na(a) || a == "--") {
        break
    } else if (!startsWith(a, "-")) {
        pos_args = c(pos_args, a)
    } else if (a == "-w" || a == "--max-workers") {
        max_workers = args[counter + 1]
        counter = counter + 1
    } else if (a == "-z" || a == "--vertical-conversion") {
        z_conversion = args[counter + 1]
        counter = counter + 1
    } else {
        stop("Invalid flag: ", a)
    }
    counter = counter + 1
}

if (length(pos_args) != 7) {
    cat(HELP_TEXT)
    quit(status=1)
}

script_dir = file.path(pos_args[1])
aoi_name = pos_args[2]
las_dir = file.path(pos_args[3])
dem_dir = file.path(pos_args[4])
las_ql = pos_args[5]
out_epsg_code = pos_args[6]
out_dir = file.path(pos_args[7])

cat("Args: ")
dput(args)

for (p in c(las_dir, dem_dir)) {
    if (! file.exists(p)) stop("Path does not exist: ", p)
}

# Setup run_r function
run_r = function(...) return(run_r_0(file.path(script_dir, "bin"), c(...)))

# Determine vertical accuracy via collection USGS quality level
vert_accuracy_m = ql_z_err(las_ql)
cat("Setting Z error to", vert_accuracy_m, "\n")

# Check validity of input EPSG code
target_epsg = paste0("EPSG:", out_epsg_code)
if (!crs_valid(target_epsg)) stop("Invalid CRS: ", target_epsg)
cat("Setting target CRS to", target_epsg, "\n")

# Ensure export directory exists
dir.create(out_dir, showWarnings=FALSE, recursive=TRUE)

# Ensure that the source DEM and point cloud each are composed of the same
# number of tiles
n_las = list.files(las_dir, ignore.case=TRUE, pattern="\\.la[sz]$") |> length()
n_tif = list.files(dem_dir, ignore.case=TRUE, pattern="\\.tiff?$") |> length()
if (
    (n_las > n_tif)
    && Sys.getenv("FSLIDAR_IGNORE_ORPHANS") != "TRUE"
) {
    stop(
        "Lidar coverage exceeds DEM coverage; ",
        "to disregard this and process collection anyway, ",
        "set `IGNORE_ORPHANS=TRUE` in init.R script (then re-run it)"
    )
}
if (
    ((1 - (n_las / n_tif)) > 0.01)
    && Sys.getenv("FSLIDAR_IGNORE_ORPHANS") != "TRUE"
) {
    stop(
        "Number of orphan DEM tiles for this collection is concerning; ",
        "to disregard this and process collection anyway, ",
        "set `IGNORE_ORPHANS=TRUE` in init.R script (then re-run it)"
    )
}

# Determine max number of parallel workers to use for processing
if ((max_workers == "") || (max_workers == "0")) {
    if (SLURM_NTASKS != "") {  # Check if var str represents int
        max_workers = as.integer(SLURM_NTASKS) - 1
    } else {
        max_workers = as.integer(parallel::detectCores() / 2)
    }
} else {
    max_workers = as.integer(max_workers)
}
cat("Setting max workers to", max_workers, "\n")

# Create DEM VRT
dem_vrt_path = file.path(out_dir, "dem.vrt")
run_r("tifs2vrt.R", dem_dir, dem_vrt_path)

# Catalog point cloud collection and create a virtual tile plan to process it
# in chunks
las_ctg_vpc_path = file.path(out_dir, "lidar.vpc")
run_r(
    "catalog_las_dir.R",
    "--max-workers", max_workers,
    las_dir,
    las_ctg_vpc_path
)

# Compute and save topographic metrics
dem_1od_dir = file.path(out_dir, "dem_1od")
run_r(
    "gen_dem_1od.R",
    "--max-workers", max_workers,
    "--vertical-conversion", z_conversion,
    dem_vrt_path,
    target_epsg,
    dem_1od_dir
)

# Generate and save PDF preview topographic products
run_r("preview.R", dem_1od_dir, file.path(out_dir, "preview_dem_1od.pdf"))

# Compute and save 20m metrics, DSM, and CHM rasters
las_1od_tiles_dir = file.path(out_dir, "las_1od_tiles")
run_r(
    "gen_las_1od_chunks.R",
    "--max-workers", max_workers,
    "--vertical-conversion", z_conversion,
    las_ctg_vpc_path,
    dem_vrt_path,
    file.path(dem_1od_dir, "Elevation_OPR.tif"),
    file.path(dem_1od_dir, "Elevation_20m.tif"),
    vert_accuracy_m,  # meters
    target_epsg,
    las_1od_tiles_dir,
    file.path(script_dir, "bin", "gen_las_1od.R")
)

# Generate and save PDF preview of random LAS derrived rasters chunk (tile)
rand_dir = list.dirs(
    path=las_1od_tiles_dir,
    full.names=TRUE,
    recursive=FALSE
)
if (length(rand_dir) == 0) {
    stop("No las 1OD tiles found")
}
rand_dir = sample(rand_dir, 1)
cat("PREVIEWING RANDOM CHUNK:", rand_dir, "\n")
pdf_fp = file.path(
    out_dir,
    paste0("preview_las_1od_random_tile_", basename(rand_dir), ".pdf")
)
run_r("preview.R", rand_dir, pdf_fp)

# Mosaic 20m, DSM, and CHM raster tiles
las_1od_mosaics_dir = file.path(out_dir, "las_1od_mosaics/")
run_r(
    "mosaic_las_1od.R",
    "--max-workers", max_workers,
    las_1od_tiles_dir,
    las_1od_mosaics_dir
)

# Generate and save PDF preview of 20m and CHM mosaics
run_r(
    "preview.R",
    las_1od_mosaics_dir,
    file.path(out_dir, "preview_las_1od_mosaics.pdf")
)

# Run post-processing on CHM and 20m mosaics
las_1od2_dir = file.path(out_dir, "las_1od_mosaics2")
run_r(
    "refine_las_1od.R",
    las_1od_mosaics_dir,
    dem_1od_dir,
    las_1od2_dir
)

# Generate and save PDF preview of post-processed 20m and CHM mosaic set
run_r(
    "preview.R",
    las_1od2_dir,
    file.path(out_dir, "preview_las_1od_mosaics2.pdf")
)

# Run validation checks on products and name them according to spec
run_r(
   "standardize.R",
   aoi_name,
   out_dir,
   file.path(out_dir, "delivery")
)
