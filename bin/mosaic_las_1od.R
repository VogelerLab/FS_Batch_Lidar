#!/usr/bin/env Rscript
# Author: Daniel Rode


# Unlayer raster product tiles and mosaic respective product tiles together.

# To avoid memory exhaustion during product generation, raster products are
# generated in chunks at a time. This script stitches those chunks together.


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Import libraries
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Import standard libraries
loadNamespace("parallel")

# Import external libraries
loadNamespace("terra")
loadNamespace("mirai")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

HELP_TEXT = "Usage: mosaic_las_1od.R [OPTIONS] TIF_TILE_DIR OUT_DIR\n"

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

grp = function(regex, string) {
    # Return all matching sub-strings.

    match_indexes = gregexpr(regex, string)
    return(regmatches(string, match_indexes))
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

get_tmp_dst_path = function(x) {
    tmp_path = file.path(dirname(x), paste0(".tmp_", basename(x)))
    return(tmp_path)
}

get_vrt_layer_names = function(vrt_path) {
    # Return vector (list) of VRT layer names.
    #
    # NOTE: terra takes a lifetime to load the VRT mosaics (probably
    # because they are often composed of thousands of tiles), so this
    # function was written to save time by simply extracting layer names
    # directly from the VRT XML.

    vrt_xml = readLines(vrt_path) |> paste(collapse=" ")

    xml_matches = grp("<Description>(.*?)</Description>", vrt_xml) |> unlist()

    layer_names = substring(xml_matches, 13 + 1, nchar(xml_matches) - 14)
    layer_names = unique(layer_names)

    return(layer_names)
}

make_vrt = function(tile_dir, product) {
    # Virtually stitch all product tiles into VRT, if VRT does not exist.
    # Return VRT path.

    # Putting under tile_dir (rather than out_dir) so that tile paths will be
    # relative to VRT
    vrt_path = file.path(dirname(tile_dir), paste0(product, ".vrt"))

    if (! file.exists(vrt_path)) {
        logm("Finding tiles...")
        tile_list = list.files(
            tile_dir,
            pattern=paste0("^", product, "\\.tif$"),
            full.names=TRUE,
            recursive=TRUE,
            include.dirs=FALSE
        )

        if (length(tile_list) == 0) {
            stop(paste0("No '", product, "' tiles found: ", tile_dir))
        }

        gdalbuildvrt_opts = c(
            "-write_absolute_path",
            "-strict"
        )
        if (Sys.getenv("FSLIDAR_LAS_1OD_CRS_DIFF_OK") == "TRUE") {
            gdalbuildvrt_opts = c(
                gdalbuildvrt_opts,
                c('-allow_projection_difference')
            )
        }

        logm("Virtually stitching tiles...")
        tmp_vrt_path = get_tmp_dst_path(vrt_path)
        rast_vrt = terra::vrt(
            tile_list,
            tmp_vrt_path,
            set_names=TRUE,
            overwrite=TRUE,
            options=gdalbuildvrt_opts
        )
        file.rename(tmp_vrt_path, vrt_path)
    }

    return(vrt_path)
}

worker = function(job) {
    # Parallel worker for converting VRT layers to individual GeoTIFFs.

    # Worker constants
    vrt_path = job$vrt_path
    product = job$product
    layer_name = job$layer_name
    dst_path = job$dst_path
    job_id = job$job_id

    # Worker Functions
    get_tmp_dst_path = function(x) {
        tmp_path = file.path(dirname(x), paste0(".tmp_", basename(x)))
        return(tmp_path)
    }

    logm = function(...) {
        # Log message to console.

        text = do.call(paste0, list(...))

        now = Sys.time()
        timestamp = format(now, "%Y-%m-%d %H:%M:%S")
        cat(paste0(
            "[", timestamp, "]: ",
            "WORKER ",
            job_id, " ",
            text,
            "\n"
        ))
    }

    tmp_dir_terra = file.path(dirname(dst_path), paste0("tmp_terra_", sample(0:999999999999, 1)))
    if(dir.exists(tmp_dir_terra)) stop("Bad luck")
    dir.create(tmp_dir_terra)
    terra::terraOptions(tempdir=tmp_dir_terra)
    terra::terraOptions(memmax=4)

    dem_20m_fp = file.path(dirname(dst_path), "..", "dem_1od", "Elevation_20m.tif")
    dem_opr_fp = file.path(dirname(dst_path), "..", "dem_1od", "Elevation_OPR.tif")

    logm("Loading VRT...")
    vrt_rast = terra::rast(vrt_path, lyrs=c(layer_name))

    logm("Converting VRT to TIFF, filling voids, and matching extents...")
    if (layer_name == "DSM") {
        dem = terra::rast(dem_opr_fp)
        filler = dem
    } else if (layer_name == "CHM") {
        dem = terra::rast(dem_opr_fp)
        filler = 0
    } else {
        dem = terra::rast(dem_20m_fp)
        filler = 0
    }

    if (!all(terra::res(vrt_rast[[layer_name]]) == terra::res(dem))) {
        stop("Product and DEM resolution do not match")
    }

    tmp_dst_path = get_tmp_dst_path(dst_path)
    product_raw = terra::crop(
        x=vrt_rast[[layer_name]],
        y=dem,
        extend=TRUE
    )
    product_filled = terra::ifel(
        is.na(product_raw) & !is.na(dem),
        filler,
        product_raw,
        filename=tmp_dst_path,
        # names=product_label,  # TODO set names here (to reduce work standardize.R has to do)
        filetype="GTiff",
        gdal=GDAL_WRITE_OPTS,
        datatype="FLT4S",  # So NoData is NaN
        overwrite=TRUE
    )
    file.rename(tmp_dst_path, dst_path)

    unlink(tmp_dir_terra, recursive=TRUE)
}

dispatcher = function(
    vrt_path,
    product,
    out_dir,
    max_workers=parallel::detectCores()
) {
    # Dispatch workers to each extract and save one VRT layer to its own
    # individual GeoTIFF raster file.

    # Build jobs list
    vrt_layers = get_vrt_layer_names(vrt_path)
    jobs = lapply(
        vrt_layers,
        function(x) {
            j = list(
                "job_id"=paste0(product, "_", x),
                "vrt_path"=vrt_path,
                "product"=product,
                "layer_name"=x,
                "dst_path"=file.path(out_dir, paste0(product, "_", x, ".tif"))
            )
            if (product == "chm" || product == "dsm") {
                j$dst_path = file.path(out_dir, paste0(product, ".tif"))
            }
            return(j)
        }
    )

    # Remove jobs that have already been done
    fn = function(x) {
        if (file.exists(x$dst_path)) {
            cat(paste0("Already exists (skipping): ", x$dst_path, "\n"))
            return(FALSE)
        } else {
            return(TRUE)
        }
    }
    jobs = Filter(fn, jobs)

    if (length(jobs) == 0) {
        cat("All jobs already complete!\n")
        return()
    }

    # Start mirai (job scheduler/manager)
    mirai::daemons(
        max_workers,
        dispatcher=TRUE,
        cleanup=TRUE,
        output=TRUE
    )

    # Load terra package on worker daemons and set global constants
    mirai::everywhere(
        {
            loadNamespace("terra")
        },
        GDAL_WRITE_OPTS=GDAL_WRITE_OPTS
    )

    # Dispatch parallel workers to process LAS catalog in chunks
    m = mirai::mirai_map(jobs, worker)
    results = m[]

    # See if any jobs failed
    any_failed = FALSE
    for (j in results) {
        if (mirai::is_mirai_error(j)) {
            any_failed = TRUE
            cat(paste("Job failed:", j, "\n"))
        }
    }

    # Shutdown mirai
    mirai::daemons(0)

    # If any jobs failed, crash
    if (any_failed) stop("Job(s) failed")
}


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Parse command line arguments
max_workers = ""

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
    } else {
        stop("Invalid flag: ", a)
    }
    counter = counter + 1
}

if (length(pos_args) != 2) {
    cat(HELP_TEXT)
    quit(status=1)
}

tile_dir = file.path(pos_args[1])
out_dir = file.path(pos_args[2])

if (max_workers == "") {
    max_workers = parallel::detectCores()
}

cat("Args: ")
dput(args)

for (p in c(tile_dir)) {
    if (! file.exists(p)) {
        stop("Path does not exist: ", p)
    }
}

# Make directory for mosaics
dir.create(out_dir, showWarnings=FALSE, recursive=TRUE)

# Mosaic 20m product tiles
logm("Virtually stitching 20m tiles...")
vrt_path_20m = make_vrt(tile_dir, "20m_raw")

logm("Converting 20m VRT to TIFF...")
dispatcher(vrt_path_20m, "20m", out_dir, max_workers)

# Mosaic CHM tiles
logm("Virtually stitching CHM tiles...")
vrt_path_chm = make_vrt(tile_dir, "chm_raw")

logm("Converting CHM VRT to TIFF...")
dispatcher(vrt_path_chm, "chm", out_dir, max_workers)

# Mosaic DSM tiles
logm("Virtually stitching DSM tiles...")
vrt_path_dsm = make_vrt(tile_dir, "dsm_raw")

logm("Converting DSM VRT to TIFF...")
dispatcher(vrt_path_dsm, "dsm", out_dir, max_workers)

logm("DONE!")
