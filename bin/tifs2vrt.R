#!/usr/bin/env Rscript
# Author: Daniel Rode


# Given a directory of GeoTIFF files, generate a VRT (virtual mosaic) of
# them.


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Configure R
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Set warning messages to display
options(warn=1)

# Print each code line as it get's executed
options(echo=FALSE)


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Import libraries
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Import external libraries
loadNamespace("terra")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Text printed when user calls this script without proper parameters
HELP_TEXT = "Usage: tifs2vrt.R TIF_DIR OUT_VRT\n"


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Functions
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

get_tmp_dst_path = function(dst_path) {
    # Return temporary path where product can be saved before it is moved to
    # final destination (this helps protect against partially written products
    # getting mistaken for correctly saved products).

    tmp_path = file.path(
        dirname(dst_path),
        paste0(".tmp_", basename(dst_path))
    )
    return(tmp_path)
}

enable_workaround = function(dem_dir) {
    # Collection CO_Southwest_NRCS_B3_2018 has some DEM tiles where the
    # vertical CRS is specified as EPSG 5703, while other tiles omit this
    # information. Even though all tiles use EPSG 6350, the verticale CRS
    # inconsistency trips up GDAL, resulting in error "gdalbuildvrt does not
    # support heterogeneous projection: expected NAD83(2011) / Conus Albers,
    # got NAD83(2011) / Conus Albers. (GDAL error 1)". This function tells the
    # workflow to workaround the issue when processing
    # CO_Southwest_NRCS_B3_2018 by forcing GDAL to ignore the CRS difference
    # (which is okay becaue the difference is cosmetic, not functional).

    tif_files = list.files(
        path=dem_dir,
        pattern="\\.tiff?$",
        full.names=TRUE,
        ignore.case=TRUE,
        recursive=FALSE
    )

    # Pattern that matches DEM tiles belonging to CO_Southwest_NRCS_B3_2018
    pattern = "^USGS_OPR_CO_Southwest_NRCS_2018_D18_w\\d{4}n\\d{4}\\.tiff?$"

    # Check every TIFF file
    for (file in tif_files) {
        if (!grepl(pattern, basename(file))) return(FALSE)

        # Check that EPSG matches expected one for CO_Southwest_NRCS_B3_2018
        r = terra::rast(file)
        crs_string = terra::crs(r, describe=TRUE)
        if ((crs_string$authority != "EPSG") || (crs_string$code != 6350)) {
            return(FALSE)
        }
    }

    # Screening passed! Collection is CO_Southwest_NRCS_B3_2018
    return(TRUE)
}


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Parse command line arguments
pos_args = commandArgs(trailingOnly=TRUE)

if (length(pos_args) != 2) {
    cat(HELP_TEXT)
    quit(status=1)
}
tif_dir = pos_args[1]
out_path = pos_args[2]

for (p in c(tif_dir)) {
    if (! file.exists(p)) {
        stop("Path does not exist: ", p)
    }
}

# Make sure destination directory exists
dir.create(dirname(out_path), showWarnings=FALSE, recursive=TRUE)

# Abort if product already exists
if (file.exists(out_path)) {
    cat(paste0("File already exists (skipping): ", out_path, "\n"))
    quit()
}

# Set GDAL VRT build flags
cat("Choosing VRT builder flags to use...\n")
gdalbuildvrt_opts = c(
    "-write_absolute_path",
    "-strict"
)
if (enable_workaround(tif_dir)) {
    # CO_Southwest_NRCS_B3_2018 collection workaround
    gdalbuildvrt_opts = c(
        "-allow_projection_difference",
        gdalbuildvrt_opts
    )
}

# Generate VRT of TIFF tiles
cat("Virtually stitching tiles...\n")
tmp_out_path = get_tmp_dst_path(out_path)
list.files(tif_dir, pattern="\\.tif$", full.names=TRUE) |>
    terra::vrt(
        tmp_out_path,
        overwrite=TRUE,
        options=gdalbuildvrt_opts
    )
file.rename(tmp_out_path, out_path)

cat("DONE!\n")
