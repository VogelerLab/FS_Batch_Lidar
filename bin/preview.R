#!/usr/bin/env Rscript
# Author: Patrick Fekety, Daniel Rode


# Generate PDF previews of raster products.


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

HELP_TEXT = "Usage: preview.R [OPTIONS] TIF_DIR OUT_PDF_PATH\n"


# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------

# Parse command line arguments
args = commandArgs(trailingOnly=TRUE)
pos_args = args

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

# Abort if product already exists
if (file.exists(out_path)) {
    cat(paste0("File already exists (skipping): ", out_path, "\n"))
    quit()
}

# Compile list of rasters to generate previews for
tif_list = list.files(tif_dir, pattern="\\.tif$", full.names=TRUE)

# Generate and save PDF previews
pdf(
    out_path,
    onefile=TRUE,
    width=10,
    height=7,
    paper='special',
    family='Courier'
)
for (tif_path in tif_list) {
    # Load raster
    r = terra::rast(tif_path)

    # Plot each layer of each raster
    for (i in seq_len(terra::nlyr(r))) {
        terra::plot(
            r[[i]],
            main=paste(basename(tif_path), "-", terra::names(r)[i])
        )
    }
}
dev.off()
