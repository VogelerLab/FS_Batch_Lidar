#!/usr/bin/env Rscript
# Author: Daniel Rode


# Check each raster product and make any changes necessary to ensure that it
# comforms to product delivery spec (and is consistent in appropriate ways to
# the other products). This includes checking for and reporting common errors
# found in products (QA tests).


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
HELP_TEXT = "Usage: standardize.R [OPTIONS] AOI_NAME EXPORTS_DIR DELIVERY_DIR\n"

# GeoTIFF creation settings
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

# Delivery filename scheme
FILENAME_MAP_CSV = "ugly_name,formal_name,hierarchy
20m_all_0p5to1_count,_NONE_,_NONE_
20m_all_0to0p5_count,_NONE_,_NONE_
20m_all_16to32_count,_NONE_,_NONE_
20m_all_1to2_count,_NONE_,_NONE_
20m_all_2to4_count,_NONE_,_NONE_
20m_all_32to48_count,_NONE_,_NONE_
20m_all_48toINF_count,_NONE_,_NONE_
20m_all_4to8_count,_NONE_,_NONE_
20m_all_8to16_count,_NONE_,_NONE_
20m_all_abv2m_count,_NONE_,_NONE_
20m_all_hp_count,_NONE_,_NONE_
20m_frst_0p5to1_count,_NONE_,_NONE_
20m_frst_0to0p5_count,_NONE_,_NONE_
20m_frst_16to32_count,_NONE_,_NONE_
20m_frst_1to2_count,_NONE_,_NONE_
20m_frst_2to4_count,_NONE_,_NONE_
20m_frst_32to48_count,_NONE_,_NONE_
20m_frst_48toINF_count,_NONE_,_NONE_
20m_frst_4to8_count,_NONE_,_NONE_
20m_frst_8to16_count,_NONE_,_NONE_
20m_frst_abv2m_count,_NONE_,_NONE_
20m_frst_hp_count,_NONE_,_NONE_
20m_frst_count,_NONE_,_NONE_
20m_all_count,AllReturns_Count_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_cv,1stReturns_4p5ftPlus_Height_CV_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_kurt,1stReturns_4p5ftPlus_Height_Kurt_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_max,1stReturns_4p5ftPlus_Height_Max_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_mean,1stReturns_4p5ftPlus_Height_Mean_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_min,1stReturns_4p5ftPlus_Height_Min_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p01,1stReturns_4p5ftPlus_Height_P01_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p02,1stReturns_4p5ftPlus_Height_P02_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p05,1stReturns_4p5ftPlus_Height_P05_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p10,1stReturns_4p5ftPlus_Height_P10_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p20,1stReturns_4p5ftPlus_Height_P20_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p25,1stReturns_4p5ftPlus_Height_P25_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p30,1stReturns_4p5ftPlus_Height_P30_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p40,1stReturns_4p5ftPlus_Height_P40_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p50,1stReturns_4p5ftPlus_Height_P50_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p60,1stReturns_4p5ftPlus_Height_P60_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p70,1stReturns_4p5ftPlus_Height_P70_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p75,1stReturns_4p5ftPlus_Height_P75_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p80,1stReturns_4p5ftPlus_Height_P80_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p90,1stReturns_4p5ftPlus_Height_P90_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p95,1stReturns_4p5ftPlus_Height_P95_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p98,1stReturns_4p5ftPlus_Height_P98_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_p99,1stReturns_4p5ftPlus_Height_P99_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_sd,1stReturns_4p5ftPlus_Height_Stddev_20m,GridMetrics/Metrics_20Meters/
20m_frst_hp_z_skew,1stReturns_4p5ftPlus_Height_Skew_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_cv,AllReturns_4p5ftPlus_Height_CV_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_kurt,AllReturns_4p5ftPlus_Height_Kurt_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_max,AllReturns_4p5ftPlus_Height_Max_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_mean,AllReturns_4p5ftPlus_Height_Mean_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_min,AllReturns_4p5ftPlus_Height_Min_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p01,AllReturns_4p5ftPlus_Height_P01_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p02,AllReturns_4p5ftPlus_Height_P02_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p05,AllReturns_4p5ftPlus_Height_P05_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p10,AllReturns_4p5ftPlus_Height_P10_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p20,AllReturns_4p5ftPlus_Height_P20_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p25,AllReturns_4p5ftPlus_Height_P25_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p30,AllReturns_4p5ftPlus_Height_P30_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p40,AllReturns_4p5ftPlus_Height_P40_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p50,AllReturns_4p5ftPlus_Height_P50_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p60,AllReturns_4p5ftPlus_Height_P60_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p70,AllReturns_4p5ftPlus_Height_P70_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p75,AllReturns_4p5ftPlus_Height_P75_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p80,AllReturns_4p5ftPlus_Height_P80_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p90,AllReturns_4p5ftPlus_Height_P90_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p95,AllReturns_4p5ftPlus_Height_P95_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p98,AllReturns_4p5ftPlus_Height_P98_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_p99,AllReturns_4p5ftPlus_Height_P99_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_sd,AllReturns_4p5ftPlus_Height_Stddev_20m,GridMetrics/Metrics_20Meters/
20m_all_hp_z_skew,AllReturns_4p5ftPlus_Height_Skew_20m,GridMetrics/Metrics_20Meters/
20m_all_0p5to1_strat,AllReturns_Strata_0p5to1m_20m,GridMetrics/StrataMetrics_20Meters/
20m_all_0to0p5_strat,AllReturns_Strata_0to0p5m_20m,GridMetrics/StrataMetrics_20Meters/
20m_all_1to2_strat,AllReturns_Strata_1to2m_20m,GridMetrics/StrataMetrics_20Meters/
20m_all_2to4_strat,AllReturns_Strata_2to4m_20m,GridMetrics/StrataMetrics_20Meters/
20m_all_4to8_strat,AllReturns_Strata_4to8m_20m,GridMetrics/StrataMetrics_20Meters/
20m_all_8to16_strat,AllReturns_Strata_8to16m_20m,GridMetrics/StrataMetrics_20Meters/
20m_all_16to32_strat,AllReturns_Strata_16to32m_20m,GridMetrics/StrataMetrics_20Meters/
20m_all_32to48_strat,AllReturns_Strata_32to48m_20m,GridMetrics/StrataMetrics_20Meters/
20m_all_48toINF_strat,AllReturns_Strata_48toINFm_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_0p5to1_strat,AllReturns_Strata_0p5to1m_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_0to0p5_strat,AllReturns_Strata_0to0p5m_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_1to2_strat,AllReturns_Strata_1to2m_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_2to4_strat,AllReturns_Strata_2to4m_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_4to8_strat,AllReturns_Strata_4to8m_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_8to16_strat,AllReturns_Strata_8to16m_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_16to32_strat,AllReturns_Strata_16to32m_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_32to48_strat,AllReturns_Strata_32to48m_20m,GridMetrics/StrataMetrics_20Meters/
20m_frst_48toINF_strat,AllReturns_Strata_48toINFm_20m,GridMetrics/StrataMetrics_20Meters/
20m_rumple_rumple,Rumple_20m,GridMetrics/Metrics_20Meters/
pnt_dn,PointDensity_20m,GridMetrics/Metrics_20Meters/
pul_dn,PulseDensity_20m,GridMetrics/Metrics_20Meters/
cc,CanopyCover_20m,GridMetrics/Metrics_20Meters/
cd,CanopyDensity_20m,GridMetrics/Metrics_20Meters/
chm,CanopyHeightModel_OPR,Mosaics/CanopyHeightModel/
dsm,DigitalSurfaceModel_OPR,Mosaics/DigitalSurfaceModel/
dsm_hillshade,DSM_Hillshade_OPR,Mosaics/DigitalSurfaceModel/
Aspect_Degrees_20m,Aspect_Degrees_20m,Mosaics/TopoMetrics_20meters/
Cosine_Slope_Aspect_Transformation_20m,Cosine_Slope_Aspect_Transformation_20m,Mosaics/TopoMetrics_20meters/
DEM_Hillshade_OPR,DEM_Hillshade_OPR,Mosaics/DigitalElevationModel/
Elevation_20m,Elevation_20m,Mosaics/TopoMetrics_20meters/
Sine_Slope_Aspect_Transformation_20m,Sine_Slope_Aspect_Transformation_20m,Mosaics/TopoMetrics_20meters/
Slope_Percent_20m,Slope_Percent_20m,Mosaics/TopoMetrics_20meters/
TPI_250m_20m,TPI_250m_20m,Mosaics/TopoMetrics_20meters/
TPI_25m_20m,TPI_25m_20m,Mosaics/TopoMetrics_20meters/
TPI_500m_20m,TPI_500m_20m,Mosaics/TopoMetrics_20meters/
Elevation_OPR,Elevation_OPR,Mosaics/DigitalElevationModel/
"
FILENAME_MAP = read.csv(text=FILENAME_MAP_CSV)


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

get_product_dst = function(out_dir, collection, fp) {
    # Return destination path for the given raster product.

    product = gsub('\\.tiff?$', '', basename(fp), ignore.case=TRUE)
    row = FILENAME_MAP[
        FILENAME_MAP$ugly_name==product,
    ]

    if (nrow(row) == 0) {
        stop(paste("Product not found in map:", product))
    } else if (nrow(row) > 1) {
        stop(paste("Map has multiple entries:", product))
    } else if (any(c(
        row$formal_name == '_NONE_',
        row$hierarchy == '_NONE_'
    ))) {
        return(NULL)
    } else {
        return(file.path(
            out_dir,
            collection,
            row$hierarchy,
            paste0(collection, '_', row$formal_name, '.tif')
        ))
    }
}

get_product_label = function(fp) {
    # Return label (name) for the given raster product.

    product = gsub('\\.tiff?$', '', basename(fp), ignore.case=TRUE)
    formal_name = FILENAME_MAP[
        FILENAME_MAP$ugly_name==product,
    ]$formal_name

    if (length(formal_name) == 0) {
        stop(paste("Product not found in map:", product))
    } else if (length(formal_name) > 1) {
        stop(paste("Map has multiple entries:", product))
    } else {
        return(formal_name)
    }
}

save_product = function(r, product_label, dst_path) {
    # Write a given raster product to file.

    tmp_path = get_tmp_dst_path(dst_path)
    terra::writeRaster(
        r,
        tmp_path,
        names=product_label,
        filetype="GTiff",
        gdal=GDAL_WRITE_OPTS,
        datatype="FLT4S",  # So NoData is NaN
        overwrite=TRUE
    )
    file.rename(tmp_path, dst_path)
}

print_status = function(fp, status, test) {
    paste0(
        status, ": ",
        test, ": ",
        normalizePath(fp), "\n"
    ) |> cat()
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
collection_name = pos_args[1]
src_dir = pos_args[2]
out_dir = pos_args[3]

cat("Args: ")
dput(args)

for (p in c(src_dir)) {
    if (! file.exists(p)) stop("Path does not exist: ", p)
}

# Ensure destination directory exists
dir.create(out_dir, showWarnings=FALSE, recursive=TRUE)

# Load DEM (baseline) raster
dem_opr = file.path(src_dir, "dem_1od", "Elevation_OPR.tif") |>
    terra::rast()
dem_20m = file.path(src_dir, "dem_1od", "Elevation_20m.tif") |>
    terra::rast()

# Setup logging to file
con = file.path(src_dir, "standardize.log") |> file()
sink(file=con, append=FALSE, type="output", split=TRUE)
sink(file=con, append=FALSE, type="message")

# Loop through all files to validate
ls_files = function(dir_fp) {
    fps = list.files(
        dir_fp,
        pattern="\\.tif?$",
        recursive=TRUE,
        full.names=TRUE,
        ignore.case=TRUE
    )
    return(fps)
}
tifs = c(
    ls_files(file.path(src_dir, 'dem_1od')),
    ls_files(file.path(src_dir, 'las_1od_mosaics')),
    ls_files(file.path(src_dir, 'las_1od_mosaics2'))
)
fix_counter = 0
for (fp in tifs) {
    trip = FALSE
    do_test = function(cond, test) {
        # Check a given condition (cond). If condition is true, print for
        # the given file (fp) that it passed the test; otherwise, print
        # that the file failed the test.

        if (cond) {
            status = "PASS"
        } else {
            status = "FAIL!"
        }
        print_status(fp, status, test)

        return(cond)
    }

    # Load product raster
    dst_fp = get_product_dst(out_dir, collection_name, fp)
    if (!is.null(dst_fp) && file.exists(dst_fp)) {
        r = terra::rast(dst_fp)
    } else {
        r = terra::rast(fp)
    }

    # Determine whether to compare against OPR DEM or 20m DEM
    if (terra::xres(r) == 20) {
        dem = dem_20m
    } else {
        dem = dem_opr
    }

    # Confirm each raster only has one band (layer)
    trip = trip || !do_test(
        terra::nlyr(r) == 1,
        "NUMBER OF BANDS"
    )

    # Ensure band label (layer name) is correct
    lab = get_product_label(fp)
    trip = trip || !do_test(
        (lab == "_NONE_") || (names(r)[[1]] == lab),
        "BAND LABEL"
    )

    # Make sure CRS matches DEM
    trip = trip || !do_test(
        terra::crs(r) == terra::crs(dem),
        "CRS"
    )

    # Confirm raster has same resolution as DEM
    trip = trip || !do_test(
        all(terra::res(r) == terra::res(dem)),
        "RESOLUTION"
    )

    # Confirm raster has same X and Y resolution
    trip = trip || !do_test(
        all(terra::xres(r) == terra::yres(r)),
        "SQUARE PIXELS"
    )

    # Confirm raster has same pixel origin as DEM
    trip = trip || !do_test(
        all(terra::origin(r) == terra::origin(dem)),
        "ORIGIN"
    )

    # Confirm raster extent matches DEM
    trip = trip || !do_test(
        all(terra::ext(r) == terra::ext(dem)),
        "EXTENT"
    )

    # Confirm raster extent aligns with (0, 0)
    e = terra::ext(r)
    rxy = terra::xres(r)
    trip = trip || !do_test(
        all(
            (e$xmin %% rxy) == 0,
            (e$xmax %% rxy) == 0,
            (e$ymin %% rxy) == 0,
            (e$ymax %% rxy) == 0
        ),
        "ORIGIN ALIGNMENT WITH (0, 0)"
    )

    # Confirm raster uses NaN as NoData value
    e = terra::ext(r)
    rxy = terra::xres(r)
    nodata_val = gsub(
        "^.+=", "",
        grep("NoData Value=", terra::describe(r), value=TRUE)
    )
    trip = trip || !do_test(
        nodata_val == "nan",
        "NODATA VALUE IS NAN"
    )

    # Rename and move or copy product to destination
    if (is.null(dst_fp) || file.exists(dst_fp)) next

    dir.create(
        dirname(dst_fp),
        showWarnings=FALSE,
        recursive=TRUE
    )
    if (trip) {
        # Copy product (and fix found issues along the way)
        cat('COPYING(+FIXING): ', fp, '  -->  ', dst_fp, '\n')
        save_product(
            terra::rast(fp),
            get_product_label(fp),
            dst_fp
        )
        fix_counter = fix_counter + 1
    } else {
        # Move and rename product
        cat('MOVING: ', fp, '  -->  ', dst_fp, '\n')
        file.rename(fp, dst_fp)
        cat(
            'MOVING: ',
            paste0(fp, '.ovr'),
            '  -->  ',
            paste0(dst_fp, '.ovr'),
            '\n'
        )
        file.rename(paste0(fp, '.ovr'), paste0(dst_fp, '.ovr'))
    }
}

# Check if products are missing
missing_counter = 0
for (fp in Map(
    function(x, y) {
        if (x == '_NONE_') return(NULL)
        file.path(
            out_dir,
            collection_name,
            x,
            paste0(collection_name, '_', y, '.tif')
        )
    },
    FILENAME_MAP[['hierarchy']],
    FILENAME_MAP[['formal_name']]
)) {
    if (is.null(fp)) next

    if (! file.exists(fp)) {
        cat("MISSING!: ", fp, '\n')
        missing_counter = missing_counter + 1
    }
}

# Print summary
cat("======================================================================\n")
cat("|-- SUMMARY ---------------------------------------------------------|\n")
cat("|                                                                    |\n")
cat("- NUMBER OF PRODUCTS MISSING:", missing_counter, "\n")
cat("- NUMBER OF PRODUCTS THAT REQUIRED FIXING:", fix_counter, "\n")
cat("- NUMBER OF PRODUCTS FIXED:", fix_counter, "\n")

# Cleanup logging
sink(file=NULL)

