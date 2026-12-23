#!/usr/bin/env Rscript
# Author: Daniel Rode


# Generate gridded vegetation metrics, Canopy Height Model (CHM), and
# Digital Surface Model (DSM) from a given point cloud. Process data in chunks.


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

# Import standard libraries
loadNamespace("parallel")

# Import third-party libraries
loadNamespace("rjson")
loadNamespace("mirai")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Text printed when user calls this script without proper parameters
HELP_TEXT = paste(
    "Usage: gen_las_1od_chunks.R CATALOG_VPC ORIGINAL_DEM_VRT",
    "REPROJECTED_DEM_OPR REPROJECTED_DEM_20M Z_ERR_M OUT_CRS OUT_DIR",
    "GEN_LAS_1OD_R_PATH\n"
)


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Functions
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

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

worker = function(job) {
    # Compute products for the given point cloud chunk.

    the_job_finished = FALSE

    # Capture worker output
    logfile = tempfile(fileext=".log")
    sink(logfile)

    # Call job code
    script_fp = job$cmd[1]
    script_args = job$cmd[-1]
    tryCatch(
        {
            script_code = readLines(script_fp)
            script_code = script_code[!grepl("^main\\(\\)$", script_code)]
            parse(text=script_code) |> eval()
            gen_las_1od(script_args)
            the_job_finished = TRUE
        },
        error = function(e) {
            cat("\n=== ERROR ===\n")
            str(e)
            cat("\nMessage:\n")
            cat(conditionMessage(e), "\n")
            cat("\nCall:\n")
            print(conditionCall(e))
            cat("\nSys.calls():\n")
            print(sys.calls())
        }
    )

    # Package worker log for returning to dispatch
    sink()
    worker_log = paste(readLines(logfile, warn=FALSE), collapse='\n')

    # Return job results to dispatch
    return(list(
        job_id=job$id,
        the_job_finished=the_job_finished,
        output=worker_log
    ))
}


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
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

if (length(pos_args) != 8) {
    cat(HELP_TEXT)
    quit(status=1)
}
ctg_vpc = file.path(pos_args[1])
dem_vrt = file.path(pos_args[2])
reprojected_dem_fp = file.path(pos_args[3])
reprojected_dem_20m_fp = file.path(pos_args[4])
z_err_m = pos_args[5]
out_crs = pos_args[6]
out_dir = file.path(pos_args[7])
gen_las_1od_fp = file.path(pos_args[8])

cat("Args: ")
dput(args)

for (p in c(ctg_vpc, dem_vrt, reprojected_dem_fp, reprojected_dem_20m_fp)) {
    if (! file.exists(p)) stop("Path does not exist: ", p)
}

# Ensure export directory exists
dir.create(out_dir, showWarnings=FALSE, recursive=TRUE)

# Compile jobs list
cat("Building point cloud 1OD jobs list...\n")
vpc = rjson::fromJSON(file=ctg_vpc)
jobs = lapply(
    vpc$features,
    function(x) { return(list(
        "id"=x[['id']],
        "cmd"=c(
            gen_las_1od_fp,
            "--bounds-wkt", sf::st_bbox(c(
                xmin=x[["properties"]][["proj:bbox"]][[1]],
                ymin=x[["properties"]][["proj:bbox"]][[2]],
                xmax=x[["properties"]][["proj:bbox"]][[3]],
                ymax=x[["properties"]][["proj:bbox"]][[4]]
            )) |> sf::st_as_sfc() |> sf::st_as_text(),
            "--vertical-conversion", z_conversion,
            ctg_vpc,
            dem_vrt,
            reprojected_dem_fp,
            reprojected_dem_20m_fp,
            z_err_m,
            out_crs,
            file.path(out_dir, x[['id']])
        )
    ));}
)

# Filter out jobs that are already complete
jobs = Filter(
    function(x) {
        chunk_dir = file.path(out_dir, x[["id"]])
        if (chunk_done(chunk_dir)) {
            cat(paste0("Job already done (skipping): ", x[['id']], "\n"))
            return(FALSE)  # Drop from jobs list
        } else {
            return(TRUE)  # Keep in jobs list
        }
    },
    jobs
)

# Quit if no jobs
len_jobs = length(jobs)
cat(paste("Number of jobs:", len_jobs, "\n"))
if (len_jobs == 0) {
    cat("No jobs to run\n")
    quit(status=0)
}

# Start mirai (job scheduler/manager) and setup worker environments
cat("Starting worker daemons...\n")
mirai::daemons(
    max_workers,
    dispatcher=TRUE,
    cleanup=TRUE
)

# Dispatch and manage parallel workers to process LAS catalog in chunks and
# wait for jobs to finish
cat("Dispatching workers...\n")

job2future = function(job) {
    return(mirai::mirai(
        { worker(job) ;},
        .args=list(
            job=job,
            worker=worker
        )
    ))
}

j_len = length(jobs)
sq_len = max_workers + 8
if (sq_len > j_len) sq_len = j_len
short_queue = lapply(
    1:sq_len,
    function(i) { job2future(jobs[[i]]) }
)

sq_index = 1
j_index = sq_len + 1
jobs_failed = 0
unstarted_jobs_queued = TRUE
while (TRUE) {
    if (!mirai::unresolved(short_queue[[sq_index]])) {
        result = short_queue[[sq_index]]$data

        tryCatch(
            {
                if (result$the_job_finished) {
                    cat("JOB FINISHED:", result$job_id, '\n')
                } else {
                    jobs_failed <<- jobs_failed + 1
                    cat("JOB FAILED:", result$job_id, '\n')
                }
                cat(result$output, '\n')
            },
            error = function(e) {
                jobs_failed <<- jobs_failed + 1
                cat("WORKER FAILED:", result, '\n')
            }
        )

        if (unstarted_jobs_queued) {
            short_queue[[sq_index]] = job2future(jobs[[j_index]])
            j_index = j_index + 1

            cat("Jobs left:", j_len - j_index + sq_len, '\n')
        }
    }

    if (!mirai::unresolved(short_queue)) break

    if ((j_index > j_len) && unstarted_jobs_queued) {
        unstarted_jobs_queued = FALSE
        next
    } else if (sq_index > sq_len) {
        sq_index = 1
    }

    sq_index = sq_index + 1
    if (sq_index > sq_len) sq_index = 1

    if (unstarted_jobs_queued) {
        Sys.sleep(0.2)
    } else {
        Sys.sleep(0.8)
    }
}

# Shutdown mirai
cat("Shutting down workers...\n")
mirai::daemons(0)

# Set exit code if any jobs failed
if (jobs_failed > 0) {
    msg = "SOME JOBS FAILED!\n"
    if (Sys.getenv("FSLIDAR_IGNORE_FAILED_CHUNKS") != "TRUE") stop(msg)
    cat(msg)
}
