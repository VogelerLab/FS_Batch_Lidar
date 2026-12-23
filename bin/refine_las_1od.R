#!/usr/bin/env Rscript
# Author: Daniel Rode


# Generate Digital Surface Model (DSM) hillshade;
# and compute canopy cover, canopy density, pulse density, point density, and
# strata metrics.


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Configure R
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Print each code line as it get's executed
options(echo=FALSE)

# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Import libraries
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Import third-party libraries
loadNamespace("terra")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Text printed when user calls this script without proper parameters
HELP_TEXT = paste(
    "Usage: refine_las_1od.R [OPTIONS] LAS_1OD_MOSAICS_DIR DEM_1OD_DIR",
    "DST_DIR\n"
)

# Raster metrics' settings
GRID_RES = 20  # Grid resolution in meters
GRID_CELL_AREA = GRID_RES^2  # Size of grid cell in square meters

# Raster write settings
GDAL_WRITE_OPTS = c(
    "NUM_THREADS=ALL_CPUS",
    "COPY_SRC_OVERVIEWS=NO",
    "TILED=YES",
    "BLOCKXSIZE=256",
    "BLOCKYSIZE=256",
    "COMPRESS=LZW",
    "PREDICTOR=3",
    "BIGTIFF=YES"
)


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Functions
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

get_tmp_dst_path = function(dst_path) {
    # Return temporary path where product can be saved before it is
    # moved to final destination (this helps protect against partially
    # written products getting mistaken for correctly saved products).

    tmp_path = file.path(
        dirname(dst_path),
        paste0(".tmp_", basename(dst_path))
    )
    return(tmp_path)
}

save_product = function(r, product_label, dst_path) {
    # Write a given raster product to file.

    tmp_path = get_tmp_dst_path(dst_path)
    terra::writeRaster(
        r,
        tmp_path,
        names=product_label,
        gdal=GDAL_WRITE_OPTS,
        filetype="GTiff",
        datatype="FLT4S",  # So NoData is NaN
        overwrite=TRUE
    )
    file.rename(tmp_path, dst_path)
}

snap_na2zero = function(r, dem) {
    # Take raster r and replace all NA pixels where dem is not NA with zeros.
    # Also make sure extent of r aligns with dem extent.

    r = terra::crop(r, dem, extend=TRUE)
    r = terra::ifel(
        is.na(r) & !is.na(dem),
        0, r
    )

    return(r)
}


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Parse command line arguments
pos_args = commandArgs(trailingOnly=TRUE)

if (length(pos_args) != 3) {
    cat(HELP_TEXT)
    quit(status=1)
}
src_dir = file.path(pos_args[1])
dem_1od_dir = file.path(pos_args[2])
out_dir = file.path(pos_args[3])

cat("Args: ")
dput(args)

for (p in c(src_dir, dem_1od_dir)) {
    if (! file.exists(p)) {
        stop("Path does not exist: ", p)
    }
}

# Ensure destination directory exists
dir.create(out_dir, showWarnings=FALSE, recursive=TRUE)

# Load DEM 20m (for determining whether NoData pixels should be NA or 0)
dem20m_fp = file.path(dem_1od_dir, "Elevation_20m.tif")
dem20m = terra::rast(dem20m_fp)

# DSM Hillshade
hillshade_product_label = "DSM_Hillshade"
dsm_hillshade_fp = file.path(out_dir, "dsm_hillshade.tif")
if (!file.exists(dsm_hillshade_fp)) {
    cat("DSM Hillshade...\n")
    dsm = terra::rast(file.path(src_dir, "dsm.tif"))
    slope_dsm = terra::terrain(
        dsm, "slope", unit="radians", neighbors=8
    )
    aspect_dsm = terra::terrain(
        dsm, "aspect", unit="radians", neighbors=8
    )
    dsm = terra::shade(
        slope_dsm,
        aspect_dsm,
        angle=c(45, 45, 45, 80),
        direction=c(225, 270, 315, 135)
    ) |> Reduce(mean, x=_)
    save_product(dsm, hillshade_product_label, dsm_hillshade_fp)
}

# Canopy cover
cc_fp = file.path(out_dir, "cc.tif")
frst_count = terra::rast(file.path(src_dir, "20m_frst_count.tif"))
if (!file.exists(cc_fp)) {
    cat("Canopy Cover...\n")
    frst_abv2m_count = terra::rast(
        file.path(src_dir, "20m_frst_abv2m_count.tif")
    )
    cc = frst_abv2m_count / frst_count
    cc = snap_na2zero(cc, dem20m)
    save_product(
        cc,
        "Canopy_Cover",
        cc_fp
    )
}

# Canopy density
cd_fp = file.path(out_dir, "cd.tif")
all_count = terra::rast(file.path(src_dir, "20m_all_count.tif"))
if (!file.exists(cd_fp)) {
    cat("Canopy Density...\n")
    all_abv2m_count = terra::rast(
        file.path(src_dir, "20m_all_abv2m_count.tif")
    )
    cd = all_abv2m_count / all_count
    cd = snap_na2zero(cd, dem20m)
    save_product(
        cd,
        "Canopy_Density",
        cd_fp
    )
}

# Pulse density
pul_dn_fp = file.path(out_dir, "pul_dn.tif")
if (!file.exists(pul_dn_fp)) {
    cat("Pulse Density...\n")
    save_product(
        frst_count / GRID_CELL_AREA,
        "Pulse_Density",
        pul_dn_fp
    )
}

# Point density
pnt_dn_fp = file.path(out_dir, "pnt_dn.tif")
if (!file.exists(pnt_dn_fp)) {
    cat("Point Density...\n")
    save_product(
        all_count / GRID_CELL_AREA,
        "Point_Density",
        pnt_dn_fp
    )
}

# Strata (proportion of returns between various height cut-offs)
for (strat_label in c(
    "0p5to1",
    "0to0p5",
    "1to2",
    "2to4",
    "4to8",
    "8to16",
    "16to32",
    "32to48",
    "48toINF"
)) {
    for (returns_label in c("all", "frst")) {
        strat_fp = file.path(
            out_dir,
            paste0("20m_", returns_label, "_", strat_label, "_strat.tif")
        )
        if (!file.exists(strat_fp)) {
            cat("Strata: computing:", strat_fp, "\n")

            full_count = all_count
            if (returns_label == "frst") {
                full_count = frst_count
            }

            count_fp = file.path(
                src_dir,
                paste0("20m_", returns_label, "_", strat_label, "_count.tif")
            )
            strat_count = terra::rast(count_fp)

            strat_propor = strat_count / full_count
            strat_propor = snap_na2zero(strat_propor, dem20m)
            save_product(
                strat_propor,
                paste0("Strata_", strat_label),
                strat_fp
            )
        }
    }
}


cat("DONE!\n")
