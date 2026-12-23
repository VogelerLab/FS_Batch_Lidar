#!/usr/bin/env Rscript
# Author: Daniel Rode (daniel.rode@colostate.edu)
# Updated: 17 December 2026


###############################################################################
# WELCOME TO FSLIDAR!
#
# This software workflow processes lidar point clouds into raster products.
#
# NOTE: The following instructions assume you already have R installed on your
#       system. If you do not have it installed yet, please download and
#       install R from https://www.r-project.org/. Or you can simply install
#       via the Windows package manager PowerShell command:
#         winget install --exact --id RProject.R
#


###############################################################################
# STEP 1: Configure workflow settings
#
# SET THE VARIABLES IN THIS SECTIOIN TO APPROPRIATE VALUES FOR THE LIDAR
# COLLECTION YOU WISH TO PROCESS
#
# NOTE: The pre-filled values are merely examples. Please change them to fit
#       your collection.
#

# Path to the directory where the code for FSLIDAR is
#CODE_DIR <- "C:/Users/drode/Desktop/FSLIDAR/code"  # EXAMPLE
CODE_DIR <- "./"

# Path to directory where output products should be saved
# (renv R library files will also get stored here)
OUT_DIR <- "./export"  # EXAMPLE

# Path to directory of source point cloud (.las/.laz) files
#LAS_DIR <- "C:/Users/drode/Desktop/FSLIDAR/test_data/import/las"  # EXAMPLE
LAS_DIR <- "./test_data/las"  # EXAMPLE

# Path to directory of source DEM (.tif/.tiff) files
#DEM_DIR <- "C:/Users/drode/Desktop/FSLIDAR/test_data/import/dem"  # EXAMPLE
DEM_DIR <- "./test_data/dem"  # EXAMPLE

# Collection name (used in product file names)
AOI_NAME <- "Collection_ABC_2026"  # Example

# Whether to convert vertical units
# NOTE: This workflow, when reprojecting, only changes horizontal units and
#       values. In order to instruct the workflow to convert vertical units
#       (heights and elevation), you must set this variable. Valid options are:
#       - "NONE"
#       - "USFT_TO_M"
#       - "IFT_TO_M"
#       "NONE" instructs the workflow *not* to perform any conversions on
#       vertical units. "USFT_TO_M" indicates that vertical units for the
#       source data are U.S. survey feet and that they should be converted so
#       that products have vertical units in meters. "IFT_TO_M" is similar to
#       "USFT_TO_M", except that it defines source vertical units as
#       international feet.
VERTICAL_CONVERSION <- "USFT_TO_M"  # EXAMPLE

# EPSG code for the desired target CRS of DEM and point clouds output raster
# products
OUT_EPSG <- 6342  # EXAMPLE

# Quality level of the source lidar data
# NOTE: For more information, see
#       https://www.usgs.gov/3d-elevation-program/topographic-data-quality-levels-qls
SRC_QL <- 2  # EXAMPLE

# By default, the workflow halts if the number of tiles in the DEM directory
# is different from that in the point cloud directory; setting this variable
# to TRUE disables that check
IGNORE_ORPHANS <- FALSE

# Max number of workers (cores/processes) the workflow is allowed to spawn to
# process data chunks in parallel; setting this variable to "" or 0 removes
# any worker cap and lets the workflow decide how many workers to use
MAX_WORKERS <- 2


###############################################################################
# STEP 2: Run workflow
#
# DO NOT EDIT ANYTHING BELOW THIS LINE UNLESS YOU KNOW WHAT YOU ARE DOING!
# DO NOT EDIT ANYTHING BELOW THIS LINE UNLESS YOU KNOW WHAT YOU ARE DOING!
# DO NOT EDIT ANYTHING BELOW THIS LINE UNLESS YOU KNOW WHAT YOU ARE DOING!
#

# Create directories
dir.create(OUT_DIR, showWarnings=FALSE, recursive=TRUE)

# Format path strings
CODE_DIR <- normalizePath(CODE_DIR, mustWork=TRUE)
OUT_DIR <- normalizePath(OUT_DIR, mustWork=TRUE)
LAS_DIR <- normalizePath(LAS_DIR, mustWork=TRUE)
DEM_DIR <- normalizePath(DEM_DIR, mustWork=TRUE)

# Unpack Windows renv libraries
status_file <- file.path(CODE_DIR, "renv/library/windows/R-4.6/unzipped.done")
windows_renv_libs_count <- file.path(
    CODE_DIR,
    'renv/library/windows/R-4.6/x86_64-w64-mingw32/'
) |> list.files() |> length()
if (
    (windows_renv_libs_count < 84)
    &&
    (!file.exists(status_file))
) {
    cat("Unpacking Windows libraries (this could take awhile)...")

    # Stitch zip file back together (split to mitigate Github hosting limits)
    parts <- sort(list.files(
        "./renv/blobs/x86_64-w64-mingw32_zip/",
        pattern="^part_",
        full.names=TRUE
    ))
    joined_zip <- file("renv_win_libs.zip", "wb")
    for (p in parts) {
        input <- file(p, "rb")
        repeat {
            bytes <- readBin(input, "raw", n=1024 * 1024)
            if (!length(bytes)) break
            writeBin(bytes, joined_zip)
        }
        close(input)
    }
    close(joined_zip)

    # Unzip library collection
    unzip(
        "renv_win_libs.zip",
        exdir=file.path(CODE_DIR, "renv/library/windows/R-4.6/")
    )
    cat("", file=status_file)
}

# Tell PROJ to download grids when needed
Sys.setenv("PROJ_NETWORK"="ON")

# Recognize package set defined in renv.lock file
renv::init(project=CODE_DIR, bare=TRUE, restart=FALSE)
renv::load(project=CODE_DIR)

# Call workflow
if (IGNORE_ORPHANS) Sys.setenv("FSLIDAR_IGNORE_ORPHANS"="TRUE")
commandArgs <- function(...) c(
    CODE_DIR,
    "--max-workers", as.character(MAX_WORKERS),
    "--vertical-conversion", VERTICAL_CONVERSION,
    AOI_NAME, LAS_DIR, DEM_DIR, SRC_QL, OUT_EPSG, OUT_DIR
)
source(file.path(CODE_DIR, "bin", "workflow.R"))
