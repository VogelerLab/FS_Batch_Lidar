#!/usr/bin/env Rscript
# Author: Daniel Rode


# Catalog a given LAS point cloud directory.


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Import libraries
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Import standard libraries
loadNamespace("parallel")

# Import external libraries
loadNamespace("lasR")


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Constants
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Text printed when user calls this script without proper parameters
HELP_TEXT = "Usage: catalog_las_dir.R LAS_DIR OUT_VPC\n"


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

las_dir = file.path(pos_args[1])
out_path = file.path(pos_args[2])

if (max_workers == "") {
    max_workers = parallel::detectCores()
}

for (p in c(las_dir)) {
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

# Configure lasR parallelism
lasR::set_parallel_strategy(lasR::concurrent_files(max_workers))

# Catalog and index point cloud collection
# NOTE: At the time of writing this code, R did not have any CRAN package for
# writing COPC files, so .lax files were used for indexing instead.
cat("Catalogging and indexing lidar...\n")
tmp_out_path = get_tmp_dst_path(out_path)
tmp2_out_path = paste0(tmp_out_path, ".2")
stage1 = lasR::write_lax(
    embedded=FALSE,
    overwrite=FALSE
)
stage2 = lasR::write_vpc(
    tmp_out_path, absolute_path=TRUE
)
pipeline = stage1 + stage2
lasR::exec(pipeline, on=las_dir)
file.rename(tmp_out_path, tmp2_out_path)

# Fix broken JSON (as of early 2026, lasR leaves some trailing commas in
# the VPC, which JSON parsers hate)
cat("Repairing VPC JSON...")
vpc_text = readChar(tmp2_out_path, file.info(tmp2_out_path)$size)
fixed_vpc_text = gsub(",(\\s*[\\}\\]])", "\\1", vpc_text, perl=TRUE)
tmp3_out_path = paste0(tmp2_out_path, ".3")
cat(fixed_vpc_text, file=tmp3_out_path)
file.rename(tmp3_out_path, out_path)
file.remove(tmp2_out_path)

cat("DONE!\n")
