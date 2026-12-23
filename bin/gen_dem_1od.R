#!/usr/bin/env Rscript
# Authors: Jessie Eastburn, Daniel Rode


# Compute and save topographic raster products, given a DEM raster.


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
loadNamespace("sf")
loadNamespace("terra")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Text printed when user calls this script without proper parameters
HELP_TEXT = "Usage: gen_dem_1od.R [OPTIONS] DEM_PATH OUT_CRS OUT_DIR\n"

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

rm_file_ext = function(file_name) {
    return(sub("\\.[^.]+$", "", file_name))
}

sa_transform = function(slope_pct, aspect_deg, trans_fn) {
    # Sine or cosine transformation. Assumes slope raster units are percent
    # and aspect raster units are degrees.
    #
    # Function code based on Stage 1976 with Evans Corrections
    # https://github.com/jeffreyevans/spatialEco/blob/master/R/sa.trans.R

    # Convert aspect to radians
    aspect_rad = aspect_deg * (pi / 180)

    # Normalize slope to 0.0 - 1.0 range
    slope_norm = slope_pct * 0.01

    # Clip slope_pct values
    slope_norm[slope_norm > 1] = 1.001

    # Apply transformation
    trans = slope_norm * trans_fn(aspect_rad)

    return(trans)
}

dyadic_round = function(num, precision=2) {
    # Round num to the nearest dyadic (binary) rational number.
    # NOTE: `precision` must be an integer.

    scale = 2^precision
    ans = round(num * scale) / scale

    return(ans)
}

ft2m = function(ft) {
    # Convert a number from international feet to meters.

    return(ft * 0.3048)
}

usft2m = function(uft) {
    # Convert a number from U.S. survey feet to meters.
    #
    # https://oceanservice.noaa.gov/geodesy/international-foot.html

    return(uft * (1200/3937))
}

dem2tpi = function(dem, rad) {
    # Take a DEM raster and compute TPI using a given window radius.

    # Define circular moving window for `focal()`
    w = terra::focalMat(
        dem,
        d=rad,  # radius of the circle in units of the crs
        type="circle",
        fillNA=FALSE
    )
    w[w > 0] = 1

    # Account for when focal window is significantly larger than raster
    orig_ext = terra::ext(dem)
    if (
        (ncol(w) > 2 * terra::ncol(dem))
        ||
        (nrow(w) > 2 * terra::nrow(dem))
    ) {
        pad_x = ceiling(ncol(w) / 2) * terra::xres(dem)
        pad_y = ceiling(nrow(w) / 2) * terra::yres(dem)

        padded_ext = terra::ext(
            terra::xmin(orig_ext) - pad_x,
            terra::xmax(orig_ext) + pad_x,
            terra::ymin(orig_ext) - pad_y,
            terra::ymax(orig_ext) + pad_y
        )
        dem = terra::extend(dem, padded_ext, fill=NA)
    }

    # Compute TPI
    local_mean = terra::focal(dem, w=w, fun=mean, na.rm=TRUE)
    tpi = dem - local_mean

    tpi = terra::crop(tpi, orig_ext)

    return(tpi)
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

get_product_dst = function(product_label, out_dir) {
    # Build and return path for a given raster product.

    dst_path = file.path(out_dir, paste0(product_label, ".tif"))
    return(dst_path)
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

get_or_gen = function(fn, product_label, out_dir) {
    # Load product from disk, unless it does not exist, then generate it, save
    # it, and then return it.

    dst_path = get_product_dst(product_label, out_dir)
    if (file.exists(dst_path)) {
        return(terra::rast(dst_path))
    } else {
        product = fn()
        save_product(product, product_label, dst_path)
        return(product)
    }
}

dispatch = function(
    jobs,
    worker,
    worker_args=list(),
    max_workers=parallel::detectCores() / 2
) {
    # Dispatch workers to work on jobs concurrently.

    # Start mirai (job scheduler/manager)
    mirai::daemons(
        max_workers,
        dispatcher=FALSE,
        cleanup=TRUE,
        output=FALSE
    )

    # Dispatch parallel workers to process LAS catalog in chunks
    job_queue = mirai::mirai_map(jobs, worker, .args=worker_args)

    # Display job results
    counter = 1
    len_jobs = length(jobs)
    any_failed = FALSE
    while (counter <= len_jobs) {
        mirai::collect_mirai(job_queue[[counter]])
        result = job_queue[[counter]]
        if (mirai::is_mirai_error(result)) {
            cat(paste0("JOB FAILED: ", result$data, "\n"))
            any_failed = TRUE
        } else {
            cat(paste0("JOB FINISHED: ", result$data, "\n"))
        }
        counter = counter + 1
    }

    # Shutdown mirai
    mirai::daemons(0)

    # If any jobs failed, crash
    if (any_failed) stop("Job(s) failed")
}

reprojection_worker = function(
    chunk_ext_arr,
    dem_opr_vrt,
    dem_opr_res,
    target_res,
    target_crs,
    dst_dir,
    chunk_size,
    buff_size,
    GDAL_WRITE_OPTS,  # Constant
    get_tmp_dst_path  # Function
) {
    # Reproject and save a given DEM chunk to the target CRS.

    loadNamespace("sf")
    loadNamespace("terra")

    xmin = chunk_ext_arr[[1]]
    xmax = chunk_ext_arr[[2]]
    ymin = chunk_ext_arr[[3]]
    ymax = chunk_ext_arr[[4]]

    chunk_ext = terra::ext(xmin, xmax, ymin, ymax)

    # Set output path
    dst_name = paste0(xmin, '_', xmax, '_', ymin, '_', ymax, '.tif')
    dst_fp = file.path(dst_dir, dst_name)
    tmp_dst_fp = get_tmp_dst_path(dst_fp)

    # Load DEM chunk
    dem_opr = terra::rast(dem_opr_vrt)
    dem_chunk = terra::crop(dem_opr, chunk_ext)

    # Setup target grid for projecting DEM chunk onto
    target_bbox = sf::st_bbox(dem_chunk, crs=sf::st_crs(dem_chunk)) |>
        sf::st_as_sfc() |>
        sf::st_transform(target_crs) |>
        sf::st_segmentize(dfMaxLength=dem_opr_res / 2) |>
        sf::st_bbox()

    target_ext = c(
        floor(target_bbox$xmin / target_res) * target_res,
        ceiling(target_bbox$xmax / target_res) * target_res,
        floor(target_bbox$ymin / target_res) * target_res,
        ceiling(target_bbox$ymax / target_res) * target_res
    )
    target_grid = terra::rast(
        extent=target_ext,
        res=target_res,
        crs=target_crs
    )

    # Reproject DEM chunk
    dem_reprojected = terra::project(
        x=dem_chunk,
        y=target_grid,
        method="mean",
        threads=TRUE,
        filename=tmp_dst_fp,
        overwrite=TRUE,
        gdal=GDAL_WRITE_OPTS
    )

    # Save chunk to destination file path
    file.rename(tmp_dst_fp, dst_fp)
}

reproject_dem = function(
    dem_opr_vrt,
    dem_dst_path,
    out_crs,
    dem_product_label,
    max_workers=parallel::detectCores(),
    chunk_size=4096,
    buff_size=32
) {
    # Reproject a DEM raster (both XY and Z, where needed). This method uses
    # buffering to avoid missing edge pixels between tiles, and chunks to avoid
    # OOM.

    workdir = file.path(dirname(dem_dst_path), "tmp_dem_proc")
    dir.create(workdir, showWarnings=FALSE, recursive=TRUE)

    # Ensure DEM pixels are square
    dem_opr = terra::rast(dem_opr_vrt)
    dem_opr_res = terra::xres(dem_opr)
    if (dem_opr_res != terra::yres(dem_opr)) stop("Pixels are not square")

    # Ensure terra knows how to convert this DEM's units to meters
    # "Get the linear units of the coordinate reference system (crs) of a
    # SpatRaster or SpatVector expressed in m. The value returned is used
    # internally to transform area and perimeter measures to meters. The
    # value returned for longitude/latitude crs is zero." (terra docs)
    dem_opr_unit_in_m = terra::linearUnits(dem_opr)
    if (dem_opr_unit_in_m == 0) stop("Cannot convert DEM units to meters")

    # Determine the length of a pixel in the target CRS's unit of measurement
    # (that would be equivalent--or as close as possible--to the source CRS's
    # pixel length)
    target_res = dem_opr_res * dem_opr_unit_in_m
    target_res = dyadic_round(target_res)

    # Process DEM in chunks
    dem_xmin = terra::xmin(dem_opr)
    dem_ymin = terra::ymin(dem_opr)
    chunk_exts = list()
    k = 1
    for (i in seq(1, ncol(dem_opr), by=chunk_size)) {
        for (j in seq(1, nrow(dem_opr), by=chunk_size)) {
            xmin = (i - buff_size) * dem_opr_res + dem_xmin
            ymin = (j - buff_size) * dem_opr_res + dem_ymin
            xmax = (i + buff_size + chunk_size) * dem_opr_res + dem_xmin
            ymax = (j + buff_size + chunk_size) * dem_opr_res + dem_ymin

            chunk_exts[[k]] = c(xmin, xmax, ymin, ymax)

            k = k + 1
        }
    }
    jobs = Filter(
        function (x) {
            xmin = x[[1]]
            xmax = x[[2]]
            ymin = x[[3]]
            ymax = x[[4]]
            file_name = paste0(xmin, '_', xmax, '_', ymin, '_', ymax, '.tif')
            if (file.path(workdir, file_name) |> file.exists()) {
                return(FALSE)  # Drop job entry (job already done)
            }
            return(TRUE)  # Keep job
        },
        chunk_exts
    )
    if (length(jobs) > 0) {
        dispatch(
            jobs,
            reprojection_worker,
            worker_args=list(
                dem_opr_vrt=dem_opr_vrt,
                dem_opr_res=dem_opr_res,
                target_res=target_res,
                target_crs=out_crs,
                dst_dir=workdir,
                chunk_size=chunk_size,
                buff_size=buff_size,
                # Constants
                GDAL_WRITE_OPTS=GDAL_WRITE_OPTS,
                # Functions
                get_tmp_dst_path=get_tmp_dst_path
            ),
            max_workers=max_workers
        )
    }

    # Stitch chunks
    tmp_out_path = file.path(workdir, ".tmp_mosaic.vrt")
    vrt_path = file.path(workdir, "mosaic.vrt")
    list.files(workdir, pattern='\\.tif$', full.names=TRUE) |>
        terra::vrt(
            tmp_out_path,
            overwrite=TRUE,
            options=c(
                "-write_absolute_path",
                "-strict"
            )
        )
    file.rename(tmp_out_path, vrt_path)

    save_product(
        terra::rast(vrt_path),
        dem_product_label,
        dem_dst_path
    )

    # Cleanup
    unlink(workdir, recursive=TRUE)
}


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Startup checks and process user input
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Parse command line arguments
max_workers = parallel::detectCores()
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
    } else if (a == "-j" || a == "--max-workers") {
        max_workers = as.integer(args[counter + 1])
        counter = counter + 1
    } else if (a == "-z" || a == "--vertical-conversion") {
        z_conversion = args[counter + 1]
        counter = counter + 1
    } else {
        stop("Invalid flag: ", a)
    }
    counter = counter + 1
}

if (length(pos_args) != 3) {
    cat(HELP_TEXT)
    quit(status=1)
}
dem_opr_vrt = pos_args[1]
out_crs = pos_args[2]
out_dir = pos_args[3]

cat("Args: ")
dput(args)

for (p in c(dem_opr_vrt)) {
    if (! file.exists(p)) {
        stop("Path does not exist: ", p)
    }
}

# Ensure destination directory exists
dir.create(out_dir, showWarnings=FALSE, recursive=TRUE)


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Ensure source DEM aligns with origin (0, 0)
dem_opr = terra::rast(dem_opr_vrt)
dem_opr_origin_xy = terra::origin(terra::rast(dem_opr))
tolerance = as.numeric(Sys.getenv("FSLIDAR_SRC_DEM_ORIGIN_TOLERANCE"))
if (is.na(tolerance)) tolerance = 0
x_offset = abs(dem_opr_origin_xy[[1]])
y_offset = abs(dem_opr_origin_xy[[2]])
if ((x_offset > tolerance) || (y_offset > tolerance)) {
    stop(paste(
        "Source DEM does not align with origin (0, 0):",
        dem_opr_origin_xy[[1]], dem_opr_origin_xy[[2]]
    ))
}

# Reproject DEM
dem_product_label = "Elevation_OPR"
dem_dst_path = file.path(out_dir, paste0(dem_product_label, ".tif"))
if (!file.exists(dem_dst_path)) {
    message("Reprojecting DEM...")
    # NOTE: Test confirmed that terra::project does not change
    # pixel values if it is asked to project a raster into a CRS
    # that the raster is already in.
    dem_tmp_path = get_tmp_dst_path(dem_dst_path)
    reproject_dem(
        dem_opr_vrt,
        dem_tmp_path,
        out_crs,
        dem_product_label,
        max_workers=max_workers
    )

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
        message("Converting vertical units...")

        terra::terraOptions(
            # memfrac=0.02,
            verbose=TRUE
        )

        dem_tmp_path2 = get_tmp_dst_path(dem_tmp_path)
        terra::app(
            terra::rast(dem_tmp_path),
            fun=z_conv_fn,
            filename=dem_tmp_path2,
            overwrite=TRUE,
            # NOTE: terra stalls when cores>1
            cores=1,
            wopt=list(gdal=GDAL_WRITE_OPTS)
        )
        file.rename(dem_tmp_path2, dem_tmp_path)
    }

    file.rename(dem_tmp_path, dem_dst_path)
}
dem = terra::rast(dem_dst_path)  # This is reprojected DEM

# Ensure reprojected DEM aligns with origin (0, 0)
dem_origin_xy = terra::origin(terra::rast(dem))
if ((dem_origin_xy[[1]] != 0) || (dem_origin_xy[[2]] != 0)) {
    stop(paste(
        "Reprojected DEM does not align with origin (0, 0):",
        dem_origin_xy[[1]], dem_origin_xy[[2]]
    ))
}

# DEM hillshade at OPR
hillshade = get_or_gen(
    fn=function() {
        slope_opr = terra::terrain(
            dem, "slope", unit="radians", neighbors=8
        )
        aspect_opr = terra::terrain(
            dem, "aspect", unit="radians", neighbors=8
        )
        terra::shade(
            slope_opr,
            aspect_opr,
            angle=c(45, 45, 45, 80),
            direction=c(225, 270, 315, 135)
        ) |> Reduce(mean, x=_)
    },
    product_label="DEM_Hillshade_OPR",
    out_dir=out_dir
)

# Resample DEM to 20m resolution
message("DEM to 20m...")
dem20 = get_or_gen(
    fn=function() {
        target_res = 20
        target_ext = c(
            floor(terra::ext(dem)$xmin / target_res) * target_res,
            ceiling(terra::ext(dem)$xmax / target_res) * target_res,
            floor(terra::ext(dem)$ymin / target_res) * target_res,
            ceiling(terra::ext(dem)$ymax / target_res) * target_res
        )
        resample_target = terra::rast(
            extent=target_ext,
            res=target_res,
            crs=terra::crs(dem)
        )

        terra::resample(
            x=dem,
            y=resample_target,
            method="mean",
            threads=TRUE
        )
    },
    product_label="Elevation_20m",
    out_dir=out_dir
)

# TPI (at 25m, 250m, and 500m radial windows)
message("TPI 25...")
tpi25 = get_or_gen(
    fn=function() {
        dem2tpi(dem20, 25)
    },
    product_label="TPI_25m_20m",
    out_dir=out_dir
)

message("TPI 250...")
tpi250 = get_or_gen(
    fn=function() {
        dem2tpi(dem20, 250)
    },
    product_label="TPI_250m_20m",
    out_dir=out_dir
)

message("TPI 500...")
tpi500 = get_or_gen(
    fn=function() {
        dem2tpi(dem20, 500)
    },
    product_label="TPI_500m_20m",
    out_dir=out_dir
)

# Aspect degrees at 20m resolution
message("Aspect...")
aspect_deg = get_or_gen(
    fn=function() {
        terra::terrain(dem20, v="aspect", unit="degrees", neighbors=8)
    },
    product_label="Aspect_Degrees_20m",
    out_dir=out_dir
)

# Slope percentage at 20m resolution from slope radians
message("Slope...")
slope_pct = get_or_gen(
    fn=function() {
        slope_rad = terra::terrain(
            dem20, v="slope", unit="radians", neighbors=8
        )
        tan(slope_rad) * 100
    },
    product_label="Slope_Percent_20m",
    out_dir=out_dir
)

# Cosine transformation
message("Cosine...")
sa_trans_cos = get_or_gen(
    fn=function() {
        sa_transform(slope_pct, aspect_deg, cos)
    },
    product_label="Cosine_Slope_Aspect_Transformation_20m",
    out_dir=out_dir
)

# Sine transformation
message("Sine...")
sa_trans_sine = get_or_gen(
    fn=function() {
        sa_transform(slope_pct, aspect_deg, sin)
    },
    product_label="Sine_Slope_Aspect_Transformation_20m",
    out_dir=out_dir
)

