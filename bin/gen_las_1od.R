#!/usr/bin/env Rscript
# Author: Daniel Rode


# Generate gridded vegetation metrics, Canopy Height Model (CHM), and
# Digital Surface Model (DSM) from a given point cloud.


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

# Import third-party libraries
loadNamespace("sf")
loadNamespace("terra")
loadNamespace("lidR")
loadNamespace("lasR")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Text printed when user calls this script without proper parameters
HELP_TEXT = paste(
    "Usage: this.R [OPTIONS] CATALOG_VPC ORIGINAL_DEM_VRT REPROJECTED_DEM_OPR",
    "REPROJECTED_DEM_20M Z_ERR_M OUT_CRS OUT_DIR\n"
)

# Raster metrics' settings
GRID_RES = 20  # Grid resolution in meters
GRID_CELL_AREA = GRID_RES^2  # Size of grid cell in square meters

# Tile edge buffer when generating gridded metrics to avoid
# edge-effects/artifacts
CHUNK_BUFFER = as.integer(GRID_RES * 2)

# Point cloud filters
LIDAR_POINT_FILTER = paste(
    # Both of these filters exclude vendor classified noise
    "-keep_class 0 1 2 3 4 5 9",
    "-drop_withheld"
)
LIDAR_ATTR_FILTER = "xyzrc"  # See https://rdrr.io/cran/lidR/man/readLAS.html

# LiDAR vegetation height delimiter (cut-off), in the point cloud's CRS units,
# (which is meters for the Black Hills collection). 1.37 meters is
# equivalent to 4.5 feet (breast height).
BREAST_HEIGHT_DELIM_M = 1.3716

# Upper and lower bounds for extraneous high/low noise cut-off
SKY_DELIM_M = 62.5  # meters - High noise delimiter (cut-off)

# Whether or not to run debugging code blocks
DEBUG = FALSE


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Functions
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

ft2m = function(ft) {
    # Convert a number from international feet to meters.

    return(ft * 0.3048)
}

usft2m = function(uft) {
    # Convert a number from U.S. survey feet to meters.
    #
    # https://oceanservice.noaa.gov/geodesy/international-foot.html

    return(uft * 1200/3937)
}

mark_chunk_empty = function(out_dir) {
    # Mark chunk as having no/not enough data to produce a product.

    dst_path = file.path(out_dir, "EMPTY.txt")
    file.create(dst_path)
}

chunk_done = function(chunk_dir) {
    # Determine if the given chunk was already fully processed.

    # If there was no data or not enough data in a chunk to product products,
    # the chunk is done (this can happen if the buffer has data, but not the
    # internals of the chunk, of if all returns get filtered out, of not
    # enough data exists for a given calculation, etc...)
    if (file.exists(file.path(chunk_dir, "EMPTY.txt"))) return(TRUE)

    # A product is done if it exists or is determined to be non-computable
    product_done = function(product_name) {
        if (any(c(
            file.exists(file.path(chunk_dir, product_name)),
            file.exists(file.path(chunk_dir, paste0(product_name, ".empty")))
        ))) {
            return(TRUE)
        }
        return(FALSE)
    }

    # If all products are done, the chunk is done
    if (all(c(
        product_done("20m_raw.tif"),
        product_done("chm_raw.tif"),
        product_done("dsm_raw.tif")
    ))) {
        return(TRUE)
    }
    return(FALSE)
}

logm = function(...) {
    # Log message to console.

    text = do.call(paste0, list(...))

    now = Sys.time()
    timestamp = format(now, "%Y-%m-%d %H:%M:%S")
    cat(paste0("[", timestamp, "]: "))
    cat(text)
    cat("\n")
}

scrub = function(variable) {
    rm(variable)
    gc(verbose=FALSE, full=TRUE)
}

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

get_chunk_files = function(vpc_path, chunk_bbox) {
    # Given a VPC, find and return the file paths of each feature that
    # intersects with the given chunk bounding box. All file paths will be
    # relative to the given VPC path.
    # NOTE: Assumes all features/assets in VPC have the same CRS.

    gdf = sf::read_sf(vpc_path)

    gdf_crs = sf::st_crs(gdf)  # EPSG 4326
    gdf_asset0_crs = sf::st_crs(gdf[['proj:wkt2']][[1]])
    chunk_bbox = sf::st_set_crs(chunk_bbox, gdf_asset0_crs)
    chunk_bbox = sf::st_transform(chunk_bbox, gdf_crs)

    matched_features = sf::st_filter(
        gdf,
        chunk_bbox,
        .predicate=sf::st_intersects
    )
    chunk_files = c(matched_features$assets.data.href)

    return(chunk_files)
}

save_raster_product = function(product, dst_path, bbox) {
    # Save a spatial raster product to file.

    # Ensure destination directory exists
    dir.create(dirname(dst_path), showWarnings=FALSE, recursive=TRUE)

    # DEBUGGING Write bbox
    if (DEBUG) {
        sf::st_write(
            bbox,
            paste0(dst_path, ".geojson"),
            layer="debug_bbox",
            append=FALSE,
            delete_dsn=TRUE  # Overwrite destination, if it exists
        )
    }

    # Trim chunk buffer off product
    logm("Clipping product...")
    clipped_product = try(terra::crop(product, bbox, mask=TRUE))
    if (class(clipped_product) == "try-error") {
        # Determine error cause and respond accordingly
        if (clipped_product == "Error : [crop] extents do not overlap\n") {
            # If chunk is empty, but buffer has points, then abort
            # attempt to write product
            logm(paste(
                "Terra could not clip product (extent mismatch); it is",
                "likely that the buffer has points, but chunk is empty"
            ))
            file.create(paste0(dst_path, '.empty'))
            return()
        } else {
            stop(clipped_product)
        }
    }
    clipped_product = terra::mask(clipped_product, terra::vect(bbox))
    logm("Done clipping")

    # Write product to disk
    logm("Writing product to disk: ", dst_path)
    tmp_path = get_tmp_dst_path(dst_path)
    terra::writeRaster(
        clipped_product, tmp_path, filetype="GTiff", overwrite=TRUE
    )
    file.rename(tmp_path, dst_path)
    logm("Done writing product")
}

gen_las_rasters = function(las, opr_res_m, ground_delim) {
    # Compute raster metrics for a given point cloud.

    # As of 2026/11, the followinig line of code is required to prevent error:
    #   > rast_stacks = gen_las_rasters(las, opr_res_m)
    #   <simpleError in LAS(D, header = rlas::header_create(D), check = F):
    #   could not find function "LAS">
    #   Error in aggregate_q(res, substitute(operators), filter, ofile, env) :
    #   Cannot evaluate the number of metrics returned by
    #   lidRmetrics::metrics_rumple(X, Y, Z, pixel_size = 1)
    #   Calls: gen_las_rasters -> <Anonymous> -> aggregate_q
    #   Execution halted
    library(lidR)

    # List of default metrics to calculate using lasR
    lasr_basic_height_metrics = c(
        # Density
        "count",
        # Height
        "z_mean",
        "z_sd",
        "z_cv",
        "z_min",
        "z_max",
        "z_skew",
        "z_kurt",
        # Percentiles
        "z_p01",
        "z_p02",
        "z_p05",
        "z_p10",
        "z_p20",
        "z_p25",
        "z_p30",
        "z_p40",
        "z_p50",
        "z_p60",
        "z_p70",
        "z_p75",
        "z_p80",
        "z_p90",
        "z_p95",
        "z_p98",
        "z_p99"
    )

    # Begin building lasR pipeline
    pipeline = list(
        # Digital Surface Model (DSM)
        "dsm"=lasR::rasterize(
            opr_res_m,
            filter=lasR::keep_first(),
            operators="Zref_max"
        ),

        # Canopy Height Model (CHM)
        "chm"=lasR::triangulate(
            max_edge=5,  # Copied value from BH
            filter="",
            use_attribute="Z"
        ) + lasR::rasterize(
            opr_res_m,
            operators="z_max"
        ),

        # Density metrics for all returns (excluding noise)
        "all"=lasR::rasterize(
            GRID_RES,
            filter="",
            operators="count"
        ),

        # Density metrics for first returns (excluding noise)
        "frst"=lasR::rasterize(
            GRID_RES,
            filter=lasR::keep_first(),
            operators="count"
        ),

        # Basic height metrics for all returns at/above breast-height
        "all_hp"=lasR::rasterize(
            GRID_RES,
            filter=paste0("Z >= ", BREAST_HEIGHT_DELIM_M),
            operators=lasr_basic_height_metrics
        ),

        # Basic height metrics for first returns at/above breast-height
        "frst_hp"=lasR::rasterize(
            GRID_RES,
            filter=c(
                lasR::keep_first(),
                paste0("Z >= ", BREAST_HEIGHT_DELIM_M)
            ),
            operators=lasr_basic_height_metrics
        ),

        # Counts to later compute canopy cover and canopy density metrics
        "all_abv2m"=lasR::rasterize(
            GRID_RES,
            filter="Z >= 2",
            operators="count"
        ),
        "frst_abv2m"=lasR::rasterize(
            GRID_RES,
            filter=c(lasR::keep_first(), "Z >= 2"),
            operators="count"
        ),

        # Rumple metrics
        "rumple"=lasR::rasterize(
            GRID_RES,
            filter="",
            # NOTE: pixel_size=1 is what is used in lidRmetrics examples on their
            # GitHub, so that is what I chose.
            lidRmetrics::metrics_rumple(X, Y, Z, pixel_size=1)
        )
    )

    # Add strata to pipeline (get counts to later compute strata metrics:
    # proportion of returns between various height cut-offs)
    get_strat = function(bot, top, further_filters) {
        return(lasR::rasterize(
            GRID_RES,
            filter=c(
                paste0("Z >= ", bot),
                paste0("Z < ", top),
                further_filters
            ),
            operators="count"
        ))
    }
    get_strat_all = function(bot, top) {
        return(get_strat(bot, top, further_filters=""))
    }
    get_strat_frst = function(bot, top) {
        return(get_strat(bot, top, further_filters=lasR::keep_first()))
    }
    pipeline = c(pipeline, list(
        "all_0to0p5"   = get_strat_all(ground_delim, 0.5),
        "all_0p5to1"   = get_strat_all(0.5,          1.0),
        "all_1to2"     = get_strat_all(1.0,          2.0),
        "all_2to4"     = get_strat_all(2.0,          4.0),
        "all_4to8"     = get_strat_all(4.0,          8.0),
        "all_8to16"    = get_strat_all(8.0,          16.0),
        "all_16to32"   = get_strat_all(16.0,         32.0),
        "all_32to48"   = get_strat_all(32.0,         48.0),
        "all_48toINF"  = get_strat_all(48.0,         9999.0)
    ))
    pipeline = c(pipeline, list(
        "frst_0to0p5"  = get_strat_frst(ground_delim, 0.5),
        "frst_0p5to1"  = get_strat_frst(0.5,          1.0),
        "frst_1to2"    = get_strat_frst(1.0,          2.0),
        "frst_2to4"    = get_strat_frst(2.0,          4.0),
        "frst_4to8"    = get_strat_frst(4.0,          8.0),
        "frst_8to16"   = get_strat_frst(8.0,          16.0),
        "frst_16to32"  = get_strat_frst(16.0,         32.0),
        "frst_32to48"  = get_strat_frst(32.0,         48.0),
        "frst_48toINF" = get_strat_frst(48.0,         9999.0)
    ))

    # Run lasR pipeline (generate rasters)
    # NOTE: lasR aligns rasters, by mandate, to (0, 0)
    # See:
    # https://github.com/r-lidar/lasR/issues/264#issuecomment-3902053026
    rast_list = lasR::exec(
        Reduce(`+`, pipeline),
        on=las,
        with=list(
            # NOTE: Since this workflow uses calls R (which can be done
            # via `lasR::callback()` or by passing an R function to
            # `lasR::rasterize()`), lasR overrides the ncores request
            # here and forces single-threaded processing (for this
            # worker). The parallelization set here will only work if
            # no lasR stages call R code.
            # See:
            # https://r-lidar.github.io/lasR/articles/r-stages.html?q=parallel#parallelisation
            #
            # NOTE: Another thing to consider when calling R functions
            # from lasR: lasR appears seems to use the extent of the
            # point cloud at the beginning of the pipleline for
            # rasters, rather than the extent of the points returned by
            # an R function. Thus, if lasR calls an R function that
            # updates the X,Y values of a point cloud, the extents of
            # the modified point cloud and the output rasters likely
            # will not match. To work around this, R functions that
            # update return positions need to save the points to a temp
            # file, and then a new lasR pipeline needs to be called on
            # that temp file so lasR respects the new point cloud
            # extent. See this warning listed in lasR's documentation:
            # https://r-lidar.github.io/lasR/reference/transform_with.html
            ncores=lasR::sequential(),
            # ncores=lasR::concurrent_points(2),
            progress=FALSE,
            # Buffer is set and handled by `dispatcher` function
            buffer=0
        )
    )

    # Seperate CHM and DSM from 20m metrics
    dsm = rast_list[[1]]
    chm = rast_list[[2]]
    gm20m_list = rast_list[-c(1, 2)]

    # Stack all raster layers and clarify raster layer names
    gm20m_layer_labels = list()
    gm20m_stage_labels = Filter(
        function(x) {
            if (x == "" || x == "chm" || x == "dsm") return(FALSE)
            return(TRUE)
        },
        names(pipeline)
    )
    for (i in seq_along(gm20m_stage_labels)) {
        stage = gm20m_stage_labels[[i]]
        gm20m_layer_labels = c(
            gm20m_layer_labels, paste0(stage, "_", names(gm20m_list[[i]]))
        )
    }
    gm20m_stack = terra::rast(gm20m_list)
    names(gm20m_stack) = gm20m_layer_labels

    names(chm) = "CHM"
    names(dsm) = "DSM"

    # Return raster stack
    return(list(
        gm20m=gm20m_stack,
        dsm=dsm,
        chm=chm
    ))
}


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

gen_las_1od = function(args) {
    # Parse command line arguments
    chunk_wkt = ""
    z_conversion = "NONE"

    pos_args = character()
    counter = 1
    while (TRUE) {
        a = args[counter]
        if (is.na(a) || a == "--") {
            break
        } else if (!startsWith(a, "-")) {
            pos_args = c(pos_args, a)
        } else if (a == "-b" || a == "--bounds-wkt") {
            chunk_wkt = args[counter + 1]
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
        stop()
    }
    ctg_vpc = file.path(pos_args[1])
    dem_vrt = file.path(pos_args[2])
    reprojected_dem_fp = file.path(pos_args[3])
    reprojected_dem_20m_fp = file.path(pos_args[4])
    z_err_m = as.numeric(pos_args[5])
    target_crs = pos_args[6]
    out_dir = file.path(pos_args[7])

    cat("Args: ")
    dput(args)

    for (p in c(ctg_vpc, dem_vrt, reprojected_dem_fp)) {
        if (! file.exists(p)) stop("Path does not exist: ", p)
    }

    # Set low noise delimiter
    ground_delim = -z_err_m  # meters

    # Ensure export directory exists
    dir.create(out_dir, showWarnings=FALSE, recursive=TRUE)

    # Determine resolution to make CHM (it should match DEM resolution)
    reprojected_dem = terra::rast(reprojected_dem_fp)
    opr_res_m = terra::xres(reprojected_dem)
    if (opr_res_m != terra::yres(reprojected_dem)) {
        stop("Reprojected DEM pixels are not square")
    }

    # Define product destination paths
    # gm20m_dst_path = file.path(out_dir, "20m.tif")
    # chm_dst_path = file.path(out_dir, "chm.tif")
    # dsm_dst_path = file.path(out_dir, "dsm.tif")
    gm20m_raw_dst_path = file.path(out_dir, "20m_raw.tif")
    chm_raw_dst_path = file.path(out_dir, "chm_raw.tif")
    dsm_raw_dst_path = file.path(out_dir, "dsm_raw.tif")

    # Check if work was already done
    if (chunk_done(out_dir)) {
        logm("Job already done")
        return()
    }

    # Ensure destination directory exists
    dir.create(out_dir, showWarnings=FALSE, recursive=TRUE)

    # Polygonize point cloud (chunk) bounding box
    if (chunk_wkt == "") {
        chunk_bounds_readlas_filter = ""
    } else {
        src_bbox = sf::st_as_sfc(chunk_wkt)
        src_buf_bbox = sf::st_buffer(src_bbox, CHUNK_BUFFER)
        chunk_bounds_readlas_filter = paste("-keep_xy",
            sf::st_bbox(src_buf_bbox)$xmin,
            sf::st_bbox(src_buf_bbox)$ymin,
            sf::st_bbox(src_buf_bbox)$xmax,
            sf::st_bbox(src_buf_bbox)$ymax
        )

        # Write chunk bbox to file
        extent_path = file.path(out_dir, "extent.geojson")
        tmp_extent_path = get_tmp_dst_path(extent_path)
        sf::st_write(
            src_bbox,
            tmp_extent_path,
            layer="chunk_extent",
            append=FALSE,
            delete_dsn=TRUE  # Overwrite destination, if it exists
        )
        file.rename(tmp_extent_path, extent_path)
    }

    # Load point cloud chunk
    logm("Loading point cloud chunk...")
    las = lidR::readLAS(
        get_chunk_files(ctg_vpc, src_buf_bbox),
        select=LIDAR_ATTR_FILTER,
        filter=paste(
            chunk_bounds_readlas_filter,
            LIDAR_POINT_FILTER
        )
    )
    if (lidR::is.empty(las)) {
        logm("Chunk is empty")
        mark_chunk_empty(out_dir)
        return()
    }
    logm("Done loading point cloud")

    # Load DEM
    logm("Loading DEM VRT...")
    dem = terra::rast(dem_vrt)
    logm("Done loading VRT")

    # Deduplicate points
    logm("Deduplicating points...")
    las = lidR::filter_duplicates(las)
    logm("Done deduplicating")

    # Normalize point cloud height
    logm("Normalizing height...")
    las = lidR::normalize_height(las, dem)
    scrub(dem)
    logm("Done normalizing")

    # Reproject
    logm("Reprojecting...")
    if (chunk_wkt == "") {
        src_bbox = sf::st_bbox(las) |> sf::st_as_sfc()
    }
    src_bbox = sf::st_set_crs(src_bbox, sf::st_crs(las))
    target_bbox = sf::st_transform(src_bbox, sf::st_crs(target_crs))
    las = sf::st_transform(las, sf::st_crs(target_crs))
    logm("Done reprojecting...")

    # Convert DEM Z (vertical) values from US feet to meters, if requested
    if (z_conversion == 'USFT_TO_M') {
        z_conv_fn = usft2m
    } else if (z_conversion == 'IFT_TO_M') {
        z_conv_fn = ft2m
    } else if (z_conversion == 'NONE') {
        z_conv_fn = NULL
    } else {
        stop(paste("Unsupported vertical conversion:", z_conversion))
    }
    message(paste("Z conversion:", z_conversion))

    if (!is.null(z_conv_fn)) {
        message(paste("Z conversion test:", 3.33, '-->', z_conv_fn(3.33)))
        logm("Converting vertical units...")
        las@data$Z = z_conv_fn(las@data$Z)
        las@data$Zref = z_conv_fn(las@data$Zref)
    }

    # Filter out noise points potentially missed by vendor
    logm("Removing additional noise...")
    las = lidR::filter_poi(las, Z < SKY_DELIM_M)
    las = lidR::filter_poi(las, Z >= ground_delim)
    logm("Done removing noise")

    # Generate products
    logm("Computing raster products...")
    rast_stacks = gen_las_rasters(las, opr_res_m, ground_delim)
    logm("Done computing products")

    # Save grid metrics
    gm20_raw = rast_stacks$gm20m
    save_raster_product(
        product=gm20_raw,
        dst_path=gm20m_raw_dst_path,
        bbox=target_bbox
    )

    # # Save post-processed version of grid metrics where voids within study area are
    # # filled with zeros
    # dem_reprojected_20m = terra::rast(reprojected_dem_20m_fp)
    # dem_reprojected_20m = terra::crop(dem_reprojected_20m, target_bbox, mask=TRUE)

    # gm20_raw_clipped = terra::crop(
    #     x=gm20_raw,
    #     y=dem_reprojected_20m,
    #     extend=TRUE
    # )
    # gm20_pit_filled = terra::ifel(
    #     is.na(gm20_raw_clipped) & !is.na(dem_reprojected_20m), 0, gm20_raw_clipped
    # )
    # save_raster_product(
    #     product=gm20_pit_filled,
    #     dst_path=gm20m_dst_path,
    #     bbox=target_bbox
    # )

    # Save CHM
    chm_raw = rast_stacks$chm
    save_raster_product(
        product=chm_raw,
        dst_path=chm_raw_dst_path,
        bbox=target_bbox
    )

    # # Save post-processed version of CHM where voids within study area are
    # # filled with zeros
    # dem_reprojected = terra::rast(reprojected_dem_fp)
    # dem_reprojected = terra::crop(dem_reprojected, target_bbox, mask=TRUE)

    # chm_raw_clipped = terra::crop(
    #     x=chm_raw,
    #     y=dem_reprojected,
    #     extend=TRUE
    # )
    # chm_pit_filled = terra::ifel(
    #     is.na(chm_raw_clipped) & !is.na(dem_reprojected),
    #     0,
    #     chm_raw_clipped
    # )
    # save_raster_product(
    #     product=chm_pit_filled,
    #     dst_path=chm_dst_path,
    #     bbox=target_bbox
    # )

    # Save DSM
    dsm_raw = rast_stacks$dsm
    save_raster_product(
        product=dsm_raw,
        dst_path=dsm_raw_dst_path,
        bbox=target_bbox
    )

    # # Save post-processed version of DSM where voids within study area are
    # # filled with DEM values
    # dsm_raw_clipped = terra::crop(
    #     x=dsm_raw,
    #     y=dem_reprojected,
    #     extend=TRUE
    # )
    # dsm_pit_filled = terra::ifel(
    #     is.na(dsm_raw_clipped) & !is.na(dem_reprojected),
    #     dem_reprojected,
    #     dsm_raw_clipped
    # )
    # save_raster_product(
    #     product=dsm_pit_filled,
    #     dst_path=dsm_dst_path,
    #     bbox=target_bbox
    # )

    logm("DONE!")
}

main = function() gen_las_1od(commandArgs(trailingOnly=TRUE))
main()
